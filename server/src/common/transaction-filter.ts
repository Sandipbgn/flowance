import { IsNumber, IsOptional, IsString, Max, MaxLength, Min } from 'class-validator';
import { Type } from 'class-transformer';
import { Between, FindOptionsWhere, ILike, LessThanOrEqual, MoreThanOrEqual } from 'typeorm';
import { assertRange } from './date-range';
import { IsoDate } from './dto/iso-date';
import { PaginationDto } from './dto/pagination.dto';
import { escapeLike } from './money';

const amount = { maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false };

export class TransactionFilterDto extends PaginationDto {
  @IsOptional() @IsString() @MaxLength(100) category?: string;
  @IsOptional() @IsoDate() startDate?: string;
  @IsOptional() @IsoDate() endDate?: string;
  @IsOptional() @Type(() => Number) @IsNumber(amount) @Min(0) @Max(1_000_000_000) minAmount?: number;
  @IsOptional() @Type(() => Number) @IsNumber(amount) @Min(0) @Max(1_000_000_000) maxAmount?: number;
  @IsOptional() @IsString() @MaxLength(100) searchTerm?: string;
}

/** Where-clause shared by income and expense listings; always scoped to the user. */
export function transactionWhere<T extends { userId: string }>(
  userId: string,
  f: TransactionFilterDto,
  extra: Record<string, unknown> = {},
): FindOptionsWhere<T> {
  assertRange(f.startDate, f.endDate, 'startDate/endDate');
  const w: Record<string, unknown> = { userId, ...extra };
  if (f.category) w.category = f.category;
  if (f.startDate && f.endDate) w.date = Between(f.startDate, f.endDate);
  else if (f.startDate) w.date = MoreThanOrEqual(f.startDate);
  else if (f.endDate) w.date = LessThanOrEqual(f.endDate);
  if (f.minAmount != null && f.maxAmount != null) w.amount = Between(f.minAmount, f.maxAmount);
  else if (f.minAmount != null) w.amount = MoreThanOrEqual(f.minAmount);
  else if (f.maxAmount != null) w.amount = LessThanOrEqual(f.maxAmount);
  if (f.searchTerm) w.description = ILike(`%${escapeLike(f.searchTerm)}%`);
  return w as FindOptionsWhere<T>;
}
