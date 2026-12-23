import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { JwtModule } from '@nestjs/jwt';
import { PassportModule } from '@nestjs/passport';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { User } from '../users/entities/user.entity';
import { JwtStrategy } from './strategies/jwt.strategy';
import { Session } from './entities/session.entity';
import { SecurityEvent } from './entities/security-event.entity';
import { SessionsService } from './sessions.service';
import { SecurityEventsService } from './security-events.service';
import { LoginThrottle } from '../../common/security/login-throttle';

@Module({
  imports: [
    TypeOrmModule.forFeature([User, Session, SecurityEvent]),
    PassportModule,
    JwtModule.register({}), // secrets/claims are passed per call (access vs refresh differ)
  ],
  controllers: [AuthController],
  providers: [AuthService, JwtStrategy, SessionsService, SecurityEventsService, LoginThrottle],
  exports: [AuthService, SessionsService, SecurityEventsService],
})
export class AuthModule {}
