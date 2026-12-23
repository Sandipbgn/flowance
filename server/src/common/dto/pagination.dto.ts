import { Type } from 'class-transformer';
import { IsInt, IsOptional, Max, Min } from 'class-validator';

export const DEFAULT_LIMIT = 50, MAX_LIMIT = 100, MAX_OFFSET = 100_000;

export class PaginationDto {
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(MAX_LIMIT) limit?: number;
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(MAX_OFFSET) offset?: number;
}

/** TypeORM take/skip with the defaults applied. */
export const page = (p: PaginationDto) => ({ take: p.limit ?? DEFAULT_LIMIT, skip: p.offset ?? 0 });
