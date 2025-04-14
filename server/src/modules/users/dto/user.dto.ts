import { IsEmail, IsOptional, IsString, IsUUID, MinLength } from 'class-validator';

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