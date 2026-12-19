import { IsIn, IsNotEmpty, IsOptional, IsString, MaxLength } from 'class-validator';

export class CreateCategoryDto {
  @IsString() @IsNotEmpty() @MaxLength(50) name: string;
  @IsIn(['income', 'expense']) type: 'income' | 'expense';
}

export class CategoryQueryDto {
  @IsOptional() @IsIn(['income', 'expense']) type?: 'income' | 'expense';
}

export class CreatePaymentMethodDto {
  @IsString() @IsNotEmpty() @MaxLength(50) name: string;
}
