import { IsBoolean, IsEmail, IsIn, IsOptional, IsString, IsUUID, Length, MaxLength, MinLength, ValidateNested } from 'class-validator';
import { Transform, Type } from 'class-transformer';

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
  
  isEmailVerified: boolean;
  
  financialGoals: any;
  
  createdAt: Date;
}

export class NotificationPrefsDto {
  @IsOptional() @IsBoolean() budgetAlerts?: boolean;
  @IsOptional() @IsBoolean() summaryReminders?: boolean;
}

export class UpdatePreferencesDto {
  @IsOptional() @IsString() @Length(3, 3) currency?: string;
  @IsOptional() @IsString() dateFormat?: string;
  @IsOptional() @IsIn(['light', 'dark', 'system']) theme?: 'light' | 'dark' | 'system';
  @IsOptional() @ValidateNested() @Type(() => NotificationPrefsDto) notifications?: NotificationPrefsDto;
}

export class DeleteAccountDto {
  @IsString() @MinLength(8) password: string;
}
