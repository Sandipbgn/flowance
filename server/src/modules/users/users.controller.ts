import { Controller, Get, Put, Delete, Body, HttpCode, Request } from '@nestjs/common';
import { Protected } from '../../common/protected.decorator';
import { UsersService } from './users.service';
import { ApiTags } from '@nestjs/swagger';
import { UpdateUserDto, UpdatePasswordDto, UserProfileDto, UpdatePreferencesDto, DeleteAccountDto } from './dto/user.dto';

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
    return this.usersService.update(req.user.id, updateUserDto);
  }

  @Put('password')
  updatePassword(
    @Request() req,
    @Body() updatePasswordDto: UpdatePasswordDto,
  ): Promise<void> {
    return this.usersService.updatePassword(req.user.id, updatePasswordDto);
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
  @HttpCode(204)
  deleteAccount(@Request() req, @Body() dto: DeleteAccountDto): Promise<void> {
    return this.usersService.deleteAccount(req.user.id, dto);
  }
}
