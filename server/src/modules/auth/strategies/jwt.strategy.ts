import { Injectable, UnauthorizedException } from '@nestjs/common';
import { PassportStrategy } from '@nestjs/passport';
import { Strategy, ExtractJwt } from 'passport-jwt';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { User } from '../../users/entities/user.entity';
import { SessionsService } from '../sessions.service';
import { environment } from '../../../config/environment.config';

@Injectable()
export class JwtStrategy extends PassportStrategy(Strategy) {
  constructor(
    @InjectRepository(User)
    private readonly userRepository: Repository<User>,
    private readonly sessions: SessionsService,
  ) {
    super({
      jwtFromRequest: ExtractJwt.fromAuthHeaderAsBearerToken(),
      ignoreExpiration: false,
      secretOrKey: environment.jwtSecret,
      algorithms: ['HS256'],
      issuer: environment.jwtIssuer,
      audience: environment.jwtAudience,
    });
  }

  async validate(payload: { sub?: string; sid?: string }) {
    if (!payload.sub || !payload.sid) throw new UnauthorizedException('Invalid token');
    const user = await this.userRepository.findOne({ where: { id: payload.sub } });
    // Revoked/expired session (logout, password change, refresh reuse) or deactivated user: token is dead immediately.
    if (!user || !user.isActive || !(await this.sessions.isActive(user.id, payload.sid))) {
      throw new UnauthorizedException('User not found or inactive');
    }
    return { id: user.id, email: user.email, firstName: user.firstName, lastName: user.lastName, sid: payload.sid };
  }
}
