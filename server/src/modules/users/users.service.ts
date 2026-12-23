import { ConflictException, Injectable, NotFoundException, UnauthorizedException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { User, Preferences, withDefaults } from './entities/user.entity';
import { UpdateUserDto, UpdatePasswordDto, UserProfileDto, UpdatePreferencesDto, DeleteAccountDto } from './dto/user.dto';
import * as bcrypt from 'bcrypt';

@Injectable()
export class UsersService {
  constructor(
    @InjectRepository(User)
    private readonly userRepository: Repository<User>,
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
    if (updateUserDto.email && updateUserDto.email !== user.email) {
      if (await this.userRepository.exists({ where: { email: updateUserDto.email } })) {
        throw new ConflictException('User with this email already exists');
      }
      user.email = updateUserDto.email;
    }
    if (updateUserDto.profilePicture) user.profilePicture = updateUserDto.profilePicture;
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

  async updatePassword(id: string, updatePasswordDto: UpdatePasswordDto): Promise<void> {
    const user = await this.userRepository.findOne({ where: { id } });
    
    if (!user) {
      throw new NotFoundException('User not found');
    }
    
    // Verify current password
    const isPasswordValid = await bcrypt.compare(
      updatePasswordDto.currentPassword,
      user.password,
    );
    
    if (!isPasswordValid) {
      throw new UnauthorizedException('Current password is incorrect');
    }
    
    // Update password
    user.password = await bcrypt.hash(updatePasswordDto.newPassword, 12);
    user.tokenVersion = (user.tokenVersion ?? 0) + 1; // signs out every other session
    await this.userRepository.save(user);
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

  /** Hard delete; owned rows go with it via ON DELETE CASCADE. */
  async deleteAccount(id: string, dto: DeleteAccountDto): Promise<void> {
    const user = await this.userRepository.findOne({ where: { id } });
    if (!user) throw new NotFoundException('User not found');
    if (!(await user.validatePassword(dto.password))) {
      throw new UnauthorizedException('Password is incorrect');
    }
    await this.userRepository.delete(id);
  }

  async updateFinancialGoals(id: string, financialGoals: any): Promise<UserProfileDto> {
    const user = await this.userRepository.findOne({ where: { id } });
    
    if (!user) {
      throw new NotFoundException('User not found');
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