import { IsDate, IsNotEmpty, IsNumber, IsOptional, IsPositive, IsString, Max, MaxLength } from 'class-validator';
import { Type } from 'class-transformer';
import { PartialType } from '@nestjs/swagger';
import { TransactionFilterDto } from '../../../common/transaction-filter';

export class CreateIncomeDto {
  @IsNumber({ maxDecimalPlaces: 2 }) @IsPositive() @Max(1_000_000_000) amount: number;
  @IsString() @IsNotEmpty() @MaxLength(255) description: string;
  @IsString() @IsNotEmpty() @MaxLength(100) category: string;
  @Type(() => Date) @IsDate() date: Date;
  @IsOptional() @IsString() @MaxLength(50) receivingMethod?: string;
  @IsOptional() @IsString() @MaxLength(1000) note?: string;
  @IsOptional() @IsString() @MaxLength(500) tags?: string;
}

export class UpdateIncomeDto extends PartialType(CreateIncomeDto) {}

export class IncomeFilterDto extends TransactionFilterDto {
  @IsOptional() @IsString() @MaxLength(50) receivingMethod?: string;
}
