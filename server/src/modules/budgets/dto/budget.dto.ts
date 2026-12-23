import { IsInt, IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, MaxLength, Min } from 'class-validator';
import { Type } from 'class-transformer';
import { OmitType, PartialType } from '@nestjs/swagger';
import { IsoDate } from '../../../common/dto/iso-date';
import { PaginationDto } from '../../../common/dto/pagination.dto';

export class CreateBudgetDto {
  /** Client-generated UUID for idempotent offline sync. */
  @IsOptional() @IsUUID() id?: string;
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }) @IsPositive() @Max(1_000_000_000) amount: number;
  /** Omit for an overall budget covering all expense categories. */
  @IsOptional() @IsString() @MaxLength(100) category?: string;
  /** Monthly budget: give month + year. */
  @IsOptional() @IsInt() @Min(1) @Max(12) month?: number;
  @IsOptional() @IsInt() @Min(2000) @Max(2200) year?: number;
  /** Custom period: give startDate + endDate (YYYY-MM-DD) instead of month + year. */
  @IsOptional() @IsoDate() startDate?: string;
  @IsOptional() @IsoDate() endDate?: string;
}

export class UpdateBudgetDto extends PartialType(OmitType(CreateBudgetDto, ['id'] as const)) {}

export class BudgetFilterDto extends PaginationDto {
  @IsOptional() @IsString() @MaxLength(100) category?: string;
  /** With year: budgets whose period overlaps that month. */
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(12) month?: number;
  @IsOptional() @Type(() => Number) @IsInt() @Min(2000) @Max(2200) year?: number;
}
