import { Controller, Get, Put, Delete, Body, HttpCode, Request, BadRequestException } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { clientInfo } from '../../common/security/client-info';

// Password-guessing with a stolen access token: tight per-user limit (relaxed under jest).
const SENSITIVE = { default: { limit: process.env.NODE_ENV === 'test' ? 10000 : 5, ttl: 60_000 } };
import { Protected } from '../../common/protected.decorator';
import { UsersService } from './users.service';
import { ApiTags } from '@nestjs/swagger';
import { UpdateUserDto, UpdatePasswordDto, UserProfileDto, UpdatePreferencesDto, DeleteAccountDto } from './dto/user.dto';

const PROFILE_FIELDS = ['firstName', 'lastName', 'phone'];

@ApiTags('Users')
@Protected()
@Controller('users')
export class UsersController {
  constructor(private readonly usersService: UsersService) {}

  @Get('profile')
  getProfile(@Request() req): Promise<UserProfileDto> {
    return this.usersService.findOne(req.user.id);
  }

  @Put('profile')
  updateProfile(
    @Request() req,
    @Body() updateUserDto: UpdateUserDto,
  ): Promise<UserProfileDto> {
    // Reject (not silently drop) unknown fields (email, isActive, password...): mass-assignment guard.
    // The global pipe has already stripped them from the DTO, so check the raw body.
    const extra = Object.keys(req.body ?? {}).filter((k) => !PROFILE_FIELDS.includes(k));
    if (extra.length) throw new BadRequestException(extra.map((k) => `property ${k} should not exist`));
    return this.usersService.update(req.user.id, updateUserDto);
  }

  @Put('password')
  @Throttle(SENSITIVE)
  @Idempotent()
  updatePassword(
    @Request() req,
    @Body() updatePasswordDto: UpdatePasswordDto,
  ): Promise<void> {
    return this.usersService.updatePassword(req.user.id, updatePasswordDto, clientInfo(req));
  }

  @Put('financial-goals')
  updateFinancialGoals(
    @Request() req,
    @Body() financialGoals: any,
  ): Promise<UserProfileDto> {
    return this.usersService.updateFinancialGoals(req.user.id, financialGoals);
  }

  @Get('preferences')
  getPreferences(@Request() req) {
    return this.usersService.getPreferences(req.user.id);
  }

  @Put('preferences')
  updatePreferences(@Request() req, @Body() dto: UpdatePreferencesDto) {
    return this.usersService.updatePreferences(req.user.id, dto);
  }

  @Delete('account')
  @Throttle(SENSITIVE)
  @HttpCode(204)
  deleteAccount(@Request() req, @Body() dto: DeleteAccountDto): Promise<void> {
    return this.usersService.deleteAccount(req.user.id, dto);
  }
}
