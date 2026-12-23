import { IsNotEmpty, IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, MaxLength, Min } from 'class-validator';
import { OmitType, PartialType } from '@nestjs/swagger';
import { IsoDate } from '../../../common/dto/iso-date';
import { PaginationDto } from '../../../common/dto/pagination.dto';
import { Trim } from '../../../common/trim';

export class CreateGoalDto {
  /** Client-generated UUID (offline create). */
  @IsOptional() @IsUUID() id?: string;
  @Trim() @IsString() @IsNotEmpty() @MaxLength(40) name: string;
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }) @IsPositive() @Max(1_000_000_000) targetAmount: number;
  @IsOptional() @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }) @Min(0) @Max(1_000_000_000) currentAmount?: number;
  @IsoDate() targetDate: string;
  @IsOptional() @IsString() @MaxLength(1000) description?: string | null;
  @IsOptional() @IsString() @MaxLength(50) iconName?: string | null;
}

export class UpdateGoalDto extends PartialType(OmitType(CreateGoalDto, ['id'] as const)) {}

export class GoalFilterDto extends PaginationDto {}
