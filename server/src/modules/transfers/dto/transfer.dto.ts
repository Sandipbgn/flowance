import { IsNumber, IsOptional, IsPositive, IsString, IsUUID, Max, MaxLength } from 'class-validator';
import { PartialType } from '@nestjs/swagger';
import { IsoDate } from '../../../common/dto/iso-date';
import { PaginationDto } from '../../../common/dto/pagination.dto';
import { Trim } from '../../../common/trim';

export class CreateTransferDto {
  @IsUUID() fromAccountId: string;
  @IsUUID() toAccountId: string;
  @IsNumber({ maxDecimalPlaces: 2, allowNaN: false, allowInfinity: false }) @IsPositive() @Max(1_000_000_000) amount: number;
  @IsoDate() date: string;
  @IsOptional() @Trim() @IsString() @MaxLength(1000) note?: string;
}

export class UpdateTransferDto extends PartialType(CreateTransferDto) {}

export class TransferFilterDto extends PaginationDto {
  @IsOptional() @IsoDate() from?: string;
  @IsOptional() @IsoDate() to?: string;
  /** Matches transfers into or out of this account. */
  @IsOptional() @IsUUID() accountId?: string;
}
