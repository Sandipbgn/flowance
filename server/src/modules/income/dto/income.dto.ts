import { IsNotEmpty, IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, MaxLength } from 'class-validator';
import { PartialType } from '@nestjs/swagger';
import { IsoDate } from '../../../common/dto/iso-date';
import { TransactionFilterDto } from '../../../common/transaction-filter';

export class CreateIncomeDto {
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }) @IsPositive() @Max(1_000_000_000) amount: number;
  @IsString() @IsNotEmpty() @MaxLength(255) description: string;
  @IsString() @IsNotEmpty() @MaxLength(100) category: string;
  @IsoDate() date: string;
  @IsOptional() @IsString() @MaxLength(50) receivingMethod?: string;
  @IsOptional() @IsString() @MaxLength(1000) note?: string;
  @IsOptional() @IsString() @MaxLength(500) tags?: string;
  /** Optional account this belongs to; must be one of the user's accounts. */
  @IsOptional() @IsUUID() accountId?: string | null;
}

export class UpdateIncomeDto extends PartialType(CreateIncomeDto) {}

export class IncomeFilterDto extends TransactionFilterDto {
  @IsOptional() @IsString() @MaxLength(50) receivingMethod?: string;
}
