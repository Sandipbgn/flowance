import { IsNotEmpty, IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, MaxLength } from 'class-validator';
import { OmitType, PartialType } from '@nestjs/swagger';
import { IsoDate } from '../../../common/dto/iso-date';
import { TransactionFilterDto } from '../../../common/transaction-filter';

export class CreateExpenseDto {
  /** Client-generated UUID, so offline clients can sync idempotently (POST with a known id updates it). */
  @IsOptional() @IsUUID() id?: string;
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }) @IsPositive() @Max(1_000_000_000) amount: number;
  @IsString() @IsNotEmpty() @MaxLength(255) description: string;
  @IsString() @IsNotEmpty() @MaxLength(100) category: string;
  @IsoDate() date: string;
  @IsOptional() @IsString() @MaxLength(50) paymentMethod?: string;
  @IsOptional() @IsString() @MaxLength(1000) note?: string;
  @IsOptional() @IsString() @MaxLength(500) tags?: string;
  /** Optional account this belongs to; must be one of the user's accounts. */
  @IsOptional() @IsUUID() accountId?: string | null;
}

export class UpdateExpenseDto extends PartialType(OmitType(CreateExpenseDto, ['id'] as const)) {}

export class ExpenseFilterDto extends TransactionFilterDto {
  @IsOptional() @IsString() @MaxLength(50) paymentMethod?: string;
}
