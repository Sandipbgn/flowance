import { ConflictException, Injectable, NotFoundException, UnauthorizedException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { DataSource, Repository } from 'typeorm';
import { User, Preferences, withDefaults } from './entities/user.entity';
import { UpdateUserDto, UpdatePasswordDto, UserProfileDto, UpdatePreferencesDto, DeleteAccountDto } from './dto/user.dto';
import * as bcrypt from 'bcrypt';
import { BadRequestException } from '@nestjs/common';
import { ClientInfo } from '../../common/security/client-info';
import { passwordProblem } from '../../common/security/password-policy';
import { IdempotencyKey } from '../../common/idempotency/idempotency-key.entity';
import { SecurityEvent } from '../auth/entities/security-event.entity';
import { Session } from '../auth/entities/session.entity';
import { SecurityEventsService } from '../auth/security-events.service';
import { environment } from '../../config/environment.config';

@Injectable()
export class UsersService {
  constructor(
    @InjectRepository(User)
    private readonly userRepository: Repository<User>,
    private readonly dataSource: DataSource,
    private readonly events: SecurityEventsService,
  ) {}

  async findOne(id: string): Promise<UserProfileDto> {
    const user = await this.userRepository.findOne({ where: { id } });
    
    if (!user) {
      throw new NotFoundException('User not found');
    }
    
    return {
      id: user.id,
      email: user.email,
      firstName: user.firstName,
      lastName: user.lastName,
      profilePicture: user.profilePicture,
      phone: user.phone,
      isEmailVerified: user.isEmailVerified,
      financialGoals: user.financialGoals,
      createdAt: user.createdAt,
    };
  }

  async update(id: string, updateUserDto: UpdateUserDto): Promise<UserProfileDto> {
    const user = await this.userRepository.findOne({ where: { id } });
    
    if (!user) {
      throw new NotFoundException('User not found');
    }
    
    // Update user properties
    if (updateUserDto.firstName) user.firstName = updateUserDto.firstName;
    if (updateUserDto.lastName) user.lastName = updateUserDto.lastName;
    if (updateUserDto.phone !== undefined) user.phone = updateUserDto.phone || null;
    
    // Save updated user
    const updatedUser = await this.userRepository.save(user);
    
    return {
      id: updatedUser.id,
      email: updatedUser.email,
      firstName: updatedUser.firstName,
      lastName: updatedUser.lastName,
      profilePicture: updatedUser.profilePicture,
      phone: updatedUser.phone,
      isEmailVerified: updatedUser.isEmailVerified,
      financialGoals: updatedUser.financialGoals,
      createdAt: updatedUser.createdAt,
    };
  }

  /** Changes the password and revokes EVERY session (this device must log in again). */
  async updatePassword(id: string, dto: UpdatePasswordDto, info?: ClientInfo): Promise<void> {
    const user = await this.userRepository.findOne({ where: { id } });
    if (!user) throw new NotFoundException('User not found');
    if (!(await bcrypt.compare(dto.currentPassword, user.password))) {
      throw new UnauthorizedException('Current password is incorrect');
    }
    const problem = passwordProblem(dto.newPassword, user.email);
    if (problem) throw new BadRequestException(problem);
    if (dto.newPassword === dto.currentPassword) throw new BadRequestException('New password must differ from the current one');
    const hash = await bcrypt.hash(dto.newPassword, environment.bcryptRounds);
    await this.dataSource.transaction(async (m) => {
      await m.update(User, { id }, { password: hash });
      await m
        .createQueryBuilder()
        .update(Session)
        .set({ revokedAt: new Date() })
        .where('"userId" = :id AND "revokedAt" IS NULL', { id })
        .execute();
    });
    await this.events.record(id, 'password_change', info);
  }

  async getPreferences(id: string): Promise<Preferences> {
    const user = await this.userRepository.findOne({ where: { id } });
    if (!user) throw new NotFoundException('User not found');
    return withDefaults(user.preferences);
  }

  async updatePreferences(id: string, dto: UpdatePreferencesDto): Promise<Preferences> {
    const user = await this.userRepository.findOne({ where: { id } });
    if (!user) throw new NotFoundException('User not found');
    const patch = JSON.parse(JSON.stringify(dto)); // drops undefined keys so they can't wipe saved values
    const current = withDefaults(user.preferences);
    user.preferences = withDefaults({ ...current, ...patch, notifications: { ...current.notifications, ...patch.notifications } });
    await this.userRepository.save(user);
    return user.preferences as Preferences;
  }

  /**
   * Hard delete in one transaction. Owned tables (expenses, income, budgets, accounts, transfers, categories,
   * payment methods, notifications, sessions) go via ON DELETE CASCADE; tables without an FK are cleared explicitly.
   * One `account_delete` audit row (user id + time only) is kept for the 90-day retention.
   */
  async deleteAccount(id: string, dto: DeleteAccountDto): Promise<void> {
    const user = await this.userRepository.findOne({ where: { id } });
    if (!user) throw new NotFoundException('User not found');
    if (!(await user.validatePassword(dto.password))) {
      throw new UnauthorizedException('Password is incorrect');
    }
    await this.dataSource.transaction(async (m) => {
      await m.delete(IdempotencyKey, { userId: id });
      await m.delete(SecurityEvent, { userId: id });
      await m.delete(User, { id });
      await m.insert(SecurityEvent, { userId: id, type: 'account_delete' });
    });
  }

  async updateFinancialGoals(id: string, financialGoals: any): Promise<UserProfileDto> {
    const user = await this.userRepository.findOne({ where: { id } });
    
    if (!user) {
      throw new NotFoundException('User not found');
    }
    
    if (!financialGoals || typeof financialGoals !== 'object' || Array.isArray(financialGoals) || JSON.stringify(financialGoals).length > 4096) {
      throw new BadRequestException('financialGoals must be a JSON object under 4 KB');
    }
    user.financialGoals = financialGoals;
    const updatedUser = await this.userRepository.save(user);
    
    return {
      id: updatedUser.id,
      email: updatedUser.email,
      firstName: updatedUser.firstName,
      lastName: updatedUser.lastName,
      profilePicture: updatedUser.profilePicture,
      phone: updatedUser.phone,
      isEmailVerified: updatedUser.isEmailVerified,
      financialGoals: updatedUser.financialGoals,
      createdAt: updatedUser.createdAt,
    };
  }
}