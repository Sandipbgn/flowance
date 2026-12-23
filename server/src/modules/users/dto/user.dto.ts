import { IsBoolean, IsEmail, IsIn, IsOptional, IsString, IsUUID, Length, Matches, MaxLength, MinLength, ValidateIf, ValidateNested } from 'class-validator';
import { Transform, Type } from 'class-transformer';
import { Trim } from '../../../common/trim';
import { MaxBytes } from '../../../common/security/password-policy';
import { CURRENCY_CODES } from '../../meta/currencies';

/** D5: only these fields. Email is read-only (no verification flow) and the avatar is initials, not a URL. */
export class UpdateUserDto {
  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(100)
  firstName?: string;

  @IsOptional()
  @Trim()
  @IsString()
  @MaxLength(100)
  lastName?: string;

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
  @MaxBytes(72)
  currentPassword: string;

  /** Policy (common list, email name) is checked in the service, where the user's email is known. */
  @IsString()
  @MinLength(8)
  @MaxBytes(72)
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
  @IsOptional() @IsString() @MaxLength(20) dateFormat?: string;
  @IsOptional() @IsIn(['light', 'dark', 'system']) theme?: 'light' | 'dark' | 'system';
  @IsOptional() @ValidateNested() @Type(() => NotificationPrefsDto) notifications?: NotificationPrefsDto;
}

export class DeleteAccountDto {
  @IsString() @MinLength(8) @MaxBytes(72) password: string;
}
