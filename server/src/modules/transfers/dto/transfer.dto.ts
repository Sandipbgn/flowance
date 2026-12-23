import { IsDate, IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, MaxLength } from 'class-validator';
import { Type } from 'class-transformer';
import { PartialType } from '@nestjs/swagger';
import { Trim } from '../../../common/trim';

export class CreateTransferDto {
  @IsUUID() fromAccountId: string;
  @IsUUID() toAccountId: string;
  @IsNumber({ maxDecimalPlaces: 2 }) @IsPositive() @Max(1_000_000_000) amount: number;
  @Type(() => Date) @IsDate() date: Date;
  @IsOptional() @Trim() @IsString() @MaxLength(1000) note?: string;
}

export class UpdateTransferDto extends PartialType(CreateTransferDto) {}

export class TransferFilterDto {
  @IsOptional() @Type(() => Date) @IsDate() from?: Date;
  @IsOptional() @Type(() => Date) @IsDate() to?: Date;
  /** Matches transfers into or out of this account. */
  @IsOptional() @IsUUID() accountId?: string;
}
