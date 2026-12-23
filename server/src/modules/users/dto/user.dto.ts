import { IsBoolean, IsEmail, IsIn, IsOptional, IsString, IsUUID, Length, Matches, MaxLength, MinLength, ValidateIf, ValidateNested } from 'class-validator';
import { Transform, Type } from 'class-transformer';
import { Trim } from '../../../common/trim';
import { CURRENCY_CODES } from '../../meta/currencies';

export class UpdateUserDto {
  @IsOptional()
  @IsString()
  @MaxLength(100)
  firstName?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  lastName?: string;

  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' ? value.trim().toLowerCase() : value))
  @IsEmail()
  @MaxLength(254)
  email?: string;
  
  @IsOptional()
  @IsString()
  @MaxLength(2048)
  profilePicture?: string;

  /** E.164-ish (+977 9812345678, (01) 555-1234); empty string clears it. */
  @Trim()
  @ValidateIf((o) => o.phone !== undefined && o.phone !== '')
  @IsString()
  @MaxLength(20)
  @Matches(/^\+?[0-9][0-9 ()-]{5,18}[0-9]$/, { message: 'phone must be a valid phone number' })
  phone?: string;
}

export class UpdatePasswordDto {
  @IsString()
  @MinLength(8)
  @MaxLength(72)
  currentPassword: string;

  @IsString()
  @MinLength(8)
  @MaxLength(72)
  newPassword: string;
}

export class UserProfileDto {
  @IsUUID()
  id: string;
  
  @IsEmail()
  email: string;
  
  @IsString()
  firstName: string;
  
  @IsString()
  lastName: string;
  
  @IsOptional()
  @IsString()
  @MaxLength(2048)
  profilePicture?: string;

  phone?: string | null;

  isEmailVerified: boolean;
  
  financialGoals: any;
  
  createdAt: Date;
}

export class NotificationPrefsDto {
  @IsOptional() @IsBoolean() budgetAlerts?: boolean;
  @IsOptional() @IsBoolean() summaryReminders?: boolean;
}

export class UpdatePreferencesDto {
  @IsOptional() @IsString() @IsIn(CURRENCY_CODES) currency?: string;
  @IsOptional() @IsString() dateFormat?: string;
  @IsOptional() @IsIn(['light', 'dark', 'system']) theme?: 'light' | 'dark' | 'system';
  @IsOptional() @ValidateNested() @Type(() => NotificationPrefsDto) notifications?: NotificationPrefsDto;
}

export class DeleteAccountDto {
  @IsString() @MinLength(8) password: string;
}
