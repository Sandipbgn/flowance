import { IsIn, IsInt, IsUUID, Matches, Max, Min } from 'class-validator';
import { MIMES } from '../attachment-file';

export const MAX_BYTES = 5 * 1024 * 1024;
export const MAX_PER_OWNER = 5;

/** Sync snapshot of an attachment (id comes from the op). */
export class CreateAttachmentDto {
  @IsIn(['expense', 'income']) ownerType: 'expense' | 'income';
  @IsUUID() ownerId: string;
  @IsIn(MIMES) mime: string;
  @IsInt() @Min(1) @Max(MAX_BYTES) size: number;
  @Matches(/^[0-9a-f]{64}$/) sha256: string;
}
