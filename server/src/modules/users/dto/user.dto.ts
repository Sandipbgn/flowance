import { IsBoolean, IsEmail, IsIn, IsOptional, IsString, IsUUID, Length, MinLength, ValidateNested } from 'class-validator';
import { Type } from 'class-transformer';

export class UpdateUserDto {
  @IsOptional()
  @IsString()
  firstName?: string;

  @IsOptional()
  @IsString()
  lastName?: string;

  @IsOptional()
  @IsEmail()
  email?: string;
  
  @IsOptional()
  @IsString()
  profilePicture?: string;
}

export class UpdatePasswordDto {
  @IsString()
  @MinLength(8)
  currentPassword: string;

  @IsString()
  @MinLength(8)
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
