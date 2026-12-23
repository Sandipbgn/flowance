import { Injectable, UnauthorizedException, ConflictException, NotFoundException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import * as bcrypt from 'bcrypt';
import { User } from '../users/entities/user.entity';
import { LoginDto, RegisterDto, AuthResponseDto } from './dto/auth.dto';
import { environment } from '../../config/environment.config';
import { ClientInfo } from '../../common/security/client-info';
import { LoginThrottle } from '../../common/security/login-throttle';
import { SessionsService } from './sessions.service';
import { SecurityEventsService } from './security-events.service';

// Compared against when the email is unknown, so "no such user" costs the same time as "wrong password".
const DUMMY_HASH = bcrypt.hashSync('not-a-real-password', environment.bcryptRounds);
const NO_INFO: ClientInfo = { ip: null, userAgent: null };

@Injectable()
export class AuthService {
  constructor(
    @InjectRepository(User)
    private readonly userRepository: Repository<User>,
    private readonly jwtService: JwtService,
    private readonly sessions: SessionsService,
    private readonly events: SecurityEventsService,
    private readonly loginThrottle: LoginThrottle,
  ) {}

  async register(registerDto: RegisterDto, info: ClientInfo = NO_INFO): Promise<AuthResponseDto> {
    // Explicit 409 is a deliberate UX-over-enumeration choice (see docs/decisions/phase2-server-auth.md A4).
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

    return this.issue(user, info);
  }

  async login(loginDto: LoginDto, info: ClientInfo = NO_INFO): Promise<AuthResponseDto> {
    this.loginThrottle.check(loginDto.email, info.ip); // 429 while blocked
    const user = await this.userRepository.findOne({
      where: { email: loginDto.email },
    });

    if (!user) {
      await bcrypt.compare(loginDto.password, DUMMY_HASH);
      this.loginThrottle.fail(loginDto.email, info.ip);
      throw new UnauthorizedException('Invalid credentials');
    }
    if (!(await user.validatePassword(loginDto.password)) || !user.isActive) {
      this.loginThrottle.fail(loginDto.email, info.ip);
      await this.events.record(user.id, 'login_fail', info);
      throw new UnauthorizedException('Invalid credentials');
    }

    this.loginThrottle.success(loginDto.email, info.ip);
    await this.events.record(user.id, 'login_ok', info);
    return this.issue(user, info);
  }

  /** Rotates the refresh token. Presenting an already-rotated token revokes the whole session (reuse detection). */
  async refresh(refreshToken: string, info: ClientInfo = NO_INFO): Promise<AuthResponseDto> {
    let p: { sub?: string; sid?: string; jti?: string };
    try {
      p = this.jwtService.verify(refreshToken, {
        secret: environment.jwtRefreshSecret,
        algorithms: ['HS256'],
        issuer: environment.jwtIssuer,
        audience: environment.jwtRefreshAudience,
      });
    } catch {
      throw new UnauthorizedException('Invalid refresh token');
    }
    if (!p.sub || !p.sid || !p.jti) throw new UnauthorizedException('Invalid refresh token');
    const user = await this.userRepository.findOne({ where: { id: p.sub } });
    if (!user || !user.isActive) throw new UnauthorizedException('Invalid refresh token');
    const r = await this.sessions.rotate(user.id, p.sid, p.jti);
    if (r.result === 'reuse') await this.events.record(user.id, 'refresh_reuse', info);
    if (r.result !== 'ok') throw new UnauthorizedException('Invalid refresh token');
    return this.toResponse(user, p.sid, r.jti!);
  }

  /** Signs out this device only. */
  logout(userId: string, sid: string) {
    return this.sessions.revoke(userId, sid);
  }

  /** Signs out every device. */
  async logoutAll(userId: string, info: ClientInfo = NO_INFO): Promise<void> {
    await this.sessions.revokeAll(userId);
    await this.events.record(userId, 'logout_all', info);
  }

  async revokeSession(userId: string, sid: string): Promise<void> {
    if (!(await this.sessions.revoke(userId, sid))) throw new NotFoundException('Session not found');
  }

  private async issue(user: User, info: ClientInfo): Promise<AuthResponseDto> {
    const { sid, jti } = await this.sessions.create(user.id, info);
    return this.toResponse(user, sid, jti);
  }

  private toResponse(user: User, sid: string, jti: string): AuthResponseDto {
    return {
      token: this.jwtService.sign(
        { sub: user.id, email: user.email, sid },
        {
          secret: environment.jwtSecret,
          expiresIn: environment.jwtExpiresIn as never,
          algorithm: 'HS256',
          issuer: environment.jwtIssuer,
          audience: environment.jwtAudience,
        },
      ),
      refreshToken: this.jwtService.sign(
        { sub: user.id, sid, jti },
        {
          secret: environment.jwtRefreshSecret,
          expiresIn: environment.jwtRefreshExpiresIn as never,
          algorithm: 'HS256',
          issuer: environment.jwtIssuer,
          audience: environment.jwtRefreshAudience,
        },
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
