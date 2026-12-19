import { IsDate, IsNotEmpty, IsNumber, IsOptional, IsPositive, IsString, MaxLength } from 'class-validator';
import { Type } from 'class-transformer';
import { PartialType } from '@nestjs/swagger';
import { TransactionFilterDto } from '../../../common/transaction-filter';

export class CreateIncomeDto {
  @IsNumber({ maxDecimalPlaces: 2 }) @IsPositive() amount: number;
  @IsString() @IsNotEmpty() description: string;
  @IsString() @IsNotEmpty() category: string;
  @Type(() => Date) @IsDate() date: Date;
  @IsOptional() @IsString() @MaxLength(50) receivingMethod?: string;
  @IsOptional() @IsString() note?: string;
  @IsOptional() @IsString() tags?: string;
}

export class UpdateIncomeDto extends PartialType(CreateIncomeDto) {}

export class IncomeFilterDto extends TransactionFilterDto {
  @IsOptional() @IsString() receivingMethod?: string;
}
