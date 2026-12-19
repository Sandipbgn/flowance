import { IsDate, IsNumber, IsOptional, IsString, MaxLength } from 'class-validator';
import { Type } from 'class-transformer';
import { Between, FindOptionsWhere, ILike, LessThanOrEqual, MoreThanOrEqual } from 'typeorm';

export class TransactionFilterDto {
  @IsOptional() @IsString() category?: string;
  @IsOptional() @Type(() => Date) @IsDate() startDate?: Date;
  @IsOptional() @Type(() => Date) @IsDate() endDate?: Date;
  @IsOptional() @IsNumber() minAmount?: number;
  @IsOptional() @IsNumber() maxAmount?: number;
  @IsOptional() @IsString() @MaxLength(100) searchTerm?: string;
}

/** Where-clause shared by income and expense listings; always scoped to the user. */
export function transactionWhere<T extends { userId: string }>(
  userId: string,
  f: TransactionFilterDto,
  extra: Record<string, unknown> = {},
): FindOptionsWhere<T> {
  const w: Record<string, unknown> = { userId, ...extra };
  if (f.category) w.category = f.category;
  if (f.startDate && f.endDate) w.date = Between(f.startDate, f.endDate);
  else if (f.startDate) w.date = MoreThanOrEqual(f.startDate);
  else if (f.endDate) w.date = LessThanOrEqual(f.endDate);
  if (f.minAmount != null && f.maxAmount != null) w.amount = Between(f.minAmount, f.maxAmount);
  else if (f.minAmount != null) w.amount = MoreThanOrEqual(f.minAmount);
  else if (f.maxAmount != null) w.amount = LessThanOrEqual(f.maxAmount);
  if (f.searchTerm) w.description = ILike(`%${f.searchTerm}%`);
  return w as FindOptionsWhere<T>;
}
