import { IsBoolean, IsIn, IsNotEmpty, IsNumber, IsOptional, IsString, Max, MaxLength, Min } from 'class-validator';
import { PartialType } from '@nestjs/swagger';
import { Trim } from '../../../common/trim';
import { ACCOUNT_TYPES } from '../entities/account.entity';

export class CreateAccountDto {
  @Trim() @IsString() @IsNotEmpty() @MaxLength(40) name: string;
  @IsIn(ACCOUNT_TYPES) type: (typeof ACCOUNT_TYPES)[number];
  @IsOptional() @IsNumber({ maxDecimalPlaces: 2 }) @Min(0) @Max(1_000_000_000) openingBalance?: number;
}

export class UpdateAccountDto extends PartialType(CreateAccountDto) {
  @IsOptional() @IsBoolean() archived?: boolean;
}

/** Sync snapshot of an account: create fields plus `archived` (the client always sends the full row). */
export class SyncAccountDto extends CreateAccountDto {
  @IsOptional() @IsBoolean() archived?: boolean;
}
