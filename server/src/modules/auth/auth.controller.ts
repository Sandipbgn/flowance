import { Controller, Post, Body, HttpCode, Req } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { AuthService } from './auth.service';
import { LoginDto, RegisterDto, RefreshDto, AuthResponseDto } from './dto/auth.dto';
import { Protected } from '../../common/protected.decorator';

// Login/register are the brute-force targets: tight per-IP limit (relaxed under jest so e2e can run).
const AUTH_LIMIT = { default: { limit: process.env.NODE_ENV === 'test' ? 10000 : 10, ttl: 60_000 } };

@ApiTags('Auth')
@Controller('auth')
export class AuthController {
  constructor(private readonly authService: AuthService) {}

  @Throttle(AUTH_LIMIT)
  @Post('register')
  register(@Body() registerDto: RegisterDto): Promise<AuthResponseDto> {
    return this.authService.register(registerDto);
  }

  @Throttle(AUTH_LIMIT)
  @Post('login') // 201 kept: the mobile client checks for it
  login(@Body() loginDto: LoginDto): Promise<AuthResponseDto> {
    return this.authService.login(loginDto);
  }

  @Throttle(AUTH_LIMIT)
  @Post('refresh')
  @HttpCode(200)
  refresh(@Body() dto: RefreshDto): Promise<AuthResponseDto> {
    return this.authService.refresh(dto.refreshToken);
  }

  /** Signs the user out of every device. */
  @Protected()
  @Post('logout')
  @HttpCode(204)
  async logout(@Req() req: { user: { id: string } }): Promise<void> {
    await this.authService.logout(req.user.id);
  }
}
