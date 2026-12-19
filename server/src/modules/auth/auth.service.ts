import { Injectable, UnauthorizedException, ConflictException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import * as bcrypt from 'bcrypt';
import { User } from '../users/entities/user.entity';
import { LoginDto, RegisterDto, AuthResponseDto } from './dto/auth.dto';
import { environment } from '../../config/environment.config';

// Compared against when the email is unknown, so "no such user" costs the same time as "wrong password".
const DUMMY_HASH = bcrypt.hashSync('not-a-real-password', environment.bcryptRounds);

@Injectable()
export class AuthService {
  constructor(
    @InjectRepository(User)
    private readonly userRepository: Repository<User>,
    private readonly jwtService: JwtService,
  ) {}

  async register(registerDto: RegisterDto): Promise<AuthResponseDto> {
    const existingUser = await this.userRepository.findOne({
      where: { email: registerDto.email },
    });
    if (existingUser) {
      throw new ConflictException('User with this email already exists');
    }

    const user = this.userRepository.create({
      ...registerDto,
      financialGoals: {},
    });
    await this.userRepository.save(user);

    return this.toResponse(user);
  }

  async login(loginDto: LoginDto): Promise<AuthResponseDto> {
    const user = await this.userRepository.findOne({
      where: { email: loginDto.email },
    });

    if (!user) {
      await bcrypt.compare(loginDto.password, DUMMY_HASH);
      throw new UnauthorizedException('Invalid credentials');
    }
    if (!(await user.validatePassword(loginDto.password)) || !user.isActive) {
      throw new UnauthorizedException('Invalid credentials');
    }

    return this.toResponse(user);
  }

  /** The refresh token carries the user's tokenVersion; logout or a password change bumps it and kills every session. */
  async refresh(refreshToken: string): Promise<AuthResponseDto> {
    let payload: { sub: string; tv?: number };
    try {
      payload = this.jwtService.verify(refreshToken, { secret: environment.jwtRefreshSecret });
    } catch {
      throw new UnauthorizedException('Invalid refresh token');
    }
    const user = await this.userRepository.findOne({ where: { id: payload.sub } });
    if (!user || !user.isActive || (payload.tv ?? 0) !== (user.tokenVersion ?? 0)) {
      throw new UnauthorizedException('Invalid refresh token');
    }
    return this.toResponse(user);
  }

  /** Signs the user out everywhere: every access and refresh token issued so far stops working. */
  async logout(userId: string): Promise<void> {
    await this.userRepository.increment({ id: userId }, 'tokenVersion', 1);
  }

  private toResponse(user: User): AuthResponseDto {
    const tv = user.tokenVersion ?? 0;
    return {
      token: this.jwtService.sign(
        { sub: user.id, email: user.email, tv },
        { secret: environment.jwtSecret, expiresIn: environment.jwtExpiresIn },
      ),
      refreshToken: this.jwtService.sign(
        { sub: user.id, tv },
        { secret: environment.jwtRefreshSecret, expiresIn: environment.jwtRefreshExpiresIn },
      ),
      user: {
        id: user.id,
        email: user.email,
        firstName: user.firstName,
        lastName: user.lastName,
        isEmailVerified: user.isEmailVerified,
      },
    };
  }
}
