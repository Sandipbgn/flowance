import { IsDateString, IsInt, IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, Min } from 'class-validator';
import { OmitType, PartialType } from '@nestjs/swagger';

export class CreateBudgetDto {
  /** Client-generated UUID for idempotent offline sync. */
  @IsOptional() @IsUUID() id?: string;
  @IsNumber({ maxDecimalPlaces: 2 }) @IsPositive() amount: number;
  /** Omit for an overall budget covering all expense categories. */
  @IsOptional() @IsString() category?: string;
  /** Monthly budget: give month + year. */
  @IsOptional() @IsInt() @Min(1) @Max(12) month?: number;
  @IsOptional() @IsInt() @Min(2000) year?: number;
  /** Custom period: give startDate + endDate (YYYY-MM-DD) instead of month + year. */
  @IsOptional() @IsDateString({ strict: true }) startDate?: string;
  @IsOptional() @IsDateString({ strict: true }) endDate?: string;
}

export class UpdateBudgetDto extends PartialType(OmitType(CreateBudgetDto, ['id'] as const)) {}

export class BudgetFilterDto {
  @IsOptional() @IsString() category?: string;
  /** With year: budgets whose period overlaps that month. */
  @IsOptional() @IsInt() @Min(1) @Max(12) month?: number;
  @IsOptional() @IsInt() @Min(2000) year?: number;
}
