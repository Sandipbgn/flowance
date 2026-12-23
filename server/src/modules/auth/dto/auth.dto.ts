import { IsEmail, IsNotEmpty, MinLength, MaxLength, IsBoolean, IsString } from 'class-validator';
import { Transform } from 'class-transformer';
import { IsAcceptablePassword, MaxBytes } from '../../../common/security/password-policy';

const normalizeEmail = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim().toLowerCase() : value;

export class LoginDto {
  @Transform(normalizeEmail)
  @IsEmail()
  @MaxLength(254)
  email: string;

  @IsString()
  @MinLength(8)
  @MaxBytes(72) // bcrypt ignores everything past 72 bytes; login keeps the old rules so old accounts still work
  password: string;
}

export class RegisterDto {
  @Transform(normalizeEmail)
  @IsEmail()
  @MaxLength(254)
  email: string;

  @IsString() @IsNotEmpty() @MaxLength(100)
  firstName: string;

  @IsString() @IsNotEmpty() @MaxLength(100)
  lastName: string;

  @IsString()
  @IsAcceptablePassword() // min 8, max 72 bytes, not common, not containing the email name
  password: string;

  @IsBoolean()
  dataPrivacyConsent: boolean;
}

export class RefreshDto {
  @IsString() @IsNotEmpty() @MaxLength(2048) refreshToken: string;
}

export class AuthResponseDto {
  token: string;
  refreshToken: string;
  user: {
    id: string;
    email: string;
    firstName: string;
    lastName: string;
    isEmailVerified: boolean;
  };
}