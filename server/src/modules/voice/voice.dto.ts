import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  IsArray,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  Matches,
  Max,
  MaxLength,
  Min,
  MinLength,
  ValidateNested,
} from 'class-validator';
import { IsoDate } from '../../common/dto/iso-date';
import { CURRENCY_CODES } from '../meta/currencies';

const NAME = { each: true } as const;
const names = () => [
  IsArray(),
  ArrayMaxSize(200),
  IsString(NAME),
  MinLength(1, NAME),
  MaxLength(60, NAME),
  Matches(/^[^\p{Cc}\p{Cf}]+$/u, {
    each: true,
    message: 'names must not contain control characters',
  }),
];
const apply =
  (ds: PropertyDecorator[]): PropertyDecorator =>
  (t, k) =>
    ds.forEach((d) => d(t, k));

export class VoiceCategoriesDto {
  @apply(names()) expense: string[] = [];
  @apply(names()) income: string[] = [];
}

/** The `context` multipart field (JSON string), validated like any body DTO: unknown fields are rejected. */
export class VoiceContextDto {
  @IsoDate() today: string;
  @IsInt() @Min(-840) @Max(840) tzOffsetMinutes: number;
  @IsIn(CURRENCY_CODES) currency: string;
  @IsOptional()
  @IsString()
  @Matches(/^[a-z]{2,3}(-[A-Za-z0-9]{2,8})?$/)
  uiLanguage?: string;
  @ValidateNested()
  @Type(() => VoiceCategoriesDto)
  categories: VoiceCategoriesDto;
  @apply(names()) accounts: string[];
}
