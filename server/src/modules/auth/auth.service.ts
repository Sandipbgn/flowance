import { Injectable, UnauthorizedException, ConflictException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { User } from '../users/entities/user.entity';
import { LoginDto, RegisterDto, AuthResponseDto } from './dto/auth.dto';
import { environment } from '../../config/environment.config';

@Injectable()
export class AuthService {
  constructor(
    @InjectRepository(User)
    private readonly userRepository: Repository<User>,
    private readonly jwtService: JwtService,
  ) {}

  async register(registerDto: RegisterDto): Promise<AuthResponseDto> {
    // Check if user with email already exists
    const existingUser = await this.userRepository.findOne({
      where: { email: registerDto.email },
    });

    if (existingUser) {
      throw new ConflictException('User with this email already exists');
    }

    // Create new user
    const user = this.userRepository.create({
      ...registerDto,
      financialGoals: {}, // Initialize empty financial goals
    });
    
    await this.userRepository.save(user);

    return this.toResponse(user);
  }

  async login(loginDto: LoginDto): Promise<AuthResponseDto> {
    // Find user by email
    const user = await this.userRepository.findOne({
      where: { email: loginDto.email },
    });

    if (!user) {
      throw new UnauthorizedException('Invalid credentials');
    }

    // Validate password
    const isPasswordValid = await user.validatePassword(loginDto.password);
    if (!isPasswordValid) {
      throw new UnauthorizedException('Invalid credentials');
    }

    return this.toResponse(user);
  }

  // ponytail: stateless refresh token (no revocation list / rotation); add a stored hash if logout-everywhere is needed.
  async refresh(refreshToken: string): Promise<AuthResponseDto> {
    let sub: string;
    try {
      ({ sub } = this.jwtService.verify(refreshToken, { secret: environment.jwtRefreshSecret }));
    } catch {
      throw new UnauthorizedException('Invalid refresh token');
    }
    const user = await this.userRepository.findOne({ where: { id: sub } });
    if (!user || !user.isActive) throw new UnauthorizedException('Invalid refresh token');
    return this.toResponse(user);
  }

  private toResponse(user: User): AuthResponseDto {
    return {
      token: this.generateToken(user),
      refreshToken: this.generateRefreshToken(user),
      user: {
        id: user.id,
        email: user.email,
        firstName: user.firstName,
        lastName: user.lastName,
        isEmailVerified: user.isEmailVerified,
      },
    };
  }

  private generateRefreshToken(user: User): string {
    return this.jwtService.sign(
      { sub: user.id },
      { secret: environment.jwtRefreshSecret, expiresIn: environment.jwtRefreshExpiresIn },
    );
  }

  private generateToken(user: User): string {
    const payload = {
      sub: user.id,
      email: user.email,
    };

    return this.jwtService.sign(payload, {
      secret: environment.jwtSecret,
      expiresIn: environment.jwtExpiresIn,
    });
  }
}