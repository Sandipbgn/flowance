import { IsIn, IsInt, IsNotEmpty, IsOptional, IsString, Matches, Max, MaxLength, Min } from 'class-validator';
import { PartialType } from '@nestjs/swagger';
import { Trim } from '../../../common/trim';

// letters/digits from any script, spaces and a few separators; no control chars or markup
const NAME = /^[\p{L}\p{N}][\p{L}\p{N} &'.,\-]*$/u;

export class CreateCategoryDto {
  @Trim() @IsString() @IsNotEmpty() @MaxLength(50) @Matches(NAME, { message: 'name contains invalid characters' }) name: string;
  @IsIn(['income', 'expense']) type: 'income' | 'expense';
  @IsOptional() @IsInt() @Min(0) @Max(100000) sortOrder?: number;
}

export class UpdateCategoryDto extends PartialType(CreateCategoryDto) {}

export class CategoryQueryDto {
  @IsOptional() @IsIn(['income', 'expense']) type?: 'income' | 'expense';
}

export class CreatePaymentMethodDto {
  @Trim() @IsString() @IsNotEmpty() @MaxLength(50) @Matches(NAME, { message: 'name contains invalid characters' }) name: string;
}
