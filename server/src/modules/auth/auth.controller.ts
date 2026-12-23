import { Controller, Post, Get, Delete, Param, ParseUUIDPipe, Body, HttpCode, Req, Res } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { Response } from 'express';
import { AuthService } from './auth.service';
import { LoginDto, RegisterDto, RefreshDto, AuthResponseDto } from './dto/auth.dto';
import { Protected } from '../../common/protected.decorator';
import { clientInfo } from '../../common/security/client-info';
import { SessionsService } from './sessions.service';
import { SecurityEventsService } from './security-events.service';

// Login/register are the brute-force targets: tight per-IP limit (relaxed under jest so e2e can run).
const AUTH_LIMIT = { default: { limit: process.env.NODE_ENV === 'test' ? 10000 : 10, ttl: 60_000 } };

type AuthedReq = { user: { id: string; sid: string }; ip?: string; headers: Record<string, unknown> };

@ApiTags('Auth')
@Controller('auth')
export class AuthController {
  constructor(
    private readonly authService: AuthService,
    private readonly sessions: SessionsService,
    private readonly events: SecurityEventsService,
  ) {}

  @Throttle(AUTH_LIMIT)
  @Post('register')
  register(@Body() registerDto: RegisterDto, @Req() req: AuthedReq): Promise<AuthResponseDto> {
    return this.authService.register(registerDto, clientInfo(req));
  }

  @Throttle(AUTH_LIMIT)
  @Post('login') // 201 kept: the mobile client checks for it
  async login(@Body() loginDto: LoginDto, @Req() req: AuthedReq, @Res({ passthrough: true }) res: Response): Promise<AuthResponseDto> {
    try {
      return await this.authService.login(loginDto, clientInfo(req));
    } catch (e: any) {
      const retry = e?.getStatus?.() === 429 && e.getResponse?.().retryAfter;
      if (retry) res.setHeader('Retry-After', String(retry));
      throw e;
    }
  }

  @Throttle(AUTH_LIMIT)
  @Post('refresh')
  @HttpCode(200)
  refresh(@Body() dto: RefreshDto, @Req() req: AuthedReq): Promise<AuthResponseDto> {
    return this.authService.refresh(dto.refreshToken, clientInfo(req));
  }

  /** Signs out this device only. */
  @Protected()
  @Post('logout')
  @HttpCode(204)
  async logout(@Req() req: AuthedReq): Promise<void> {
    await this.authService.logout(req.user.id, req.user.sid);
  }

  /** Signs out every device. */
  @Protected()
  @Post('logout-all')
  @HttpCode(204)
  async logoutAll(@Req() req: AuthedReq): Promise<void> {
    await this.authService.logoutAll(req.user.id, clientInfo(req));
  }

  @Protected()
  @Get('sessions')
  async listSessions(@Req() req: AuthedReq) {
    return (await this.sessions.list(req.user.id)).map((s) => ({ ...s, current: s.id === req.user.sid }));
  }

  @Protected()
  @Delete('sessions/:id')
  @HttpCode(204)
  revokeSession(@Req() req: AuthedReq, @Param('id', ParseUUIDPipe) id: string): Promise<void> {
    return this.authService.revokeSession(req.user.id, id);
  }

  /** The 50 most recent security events for the signed-in user. */
  @Protected()
  @Get('security-events')
  securityEvents(@Req() req: AuthedReq) {
    return this.events.recent(req.user.id);
  }
}
