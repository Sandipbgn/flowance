import { IsDate, IsNotEmpty, IsNumber, IsOptional, IsPositive, IsString, IsUUID, MaxLength } from 'class-validator';
import { Type } from 'class-transformer';
import { OmitType, PartialType } from '@nestjs/swagger';
import { TransactionFilterDto } from '../../../common/transaction-filter';

export class CreateExpenseDto {
  /** Client-generated UUID, so offline clients can sync idempotently (POST with a known id updates it). */
  @IsOptional() @IsUUID() id?: string;
  @IsNumber({ maxDecimalPlaces: 2 }) @IsPositive() amount: number;
  @IsString() @IsNotEmpty() description: string;
  @IsString() @IsNotEmpty() category: string;
  @Type(() => Date) @IsDate() date: Date;
  @IsOptional() @IsString() @MaxLength(50) paymentMethod?: string;
  @IsOptional() @IsString() note?: string;
  @IsOptional() @IsString() tags?: string;
}

export class UpdateExpenseDto extends PartialType(OmitType(CreateExpenseDto, ['id'] as const)) {}

export class ExpenseFilterDto extends TransactionFilterDto {
  @IsOptional() @IsString() paymentMethod?: string;
}
