import { ArrayMaxSize, IsArray, IsIn, IsInt, IsObject, IsOptional, IsUUID, Max, Min } from 'class-validator';
import { Type } from 'class-transformer';
import { ENTITY_NAMES } from './sync.entities-map';

export const MAX_OPS = 100, MAX_PULL = 500;

export class PullQueryDto {
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(Number.MAX_SAFE_INTEGER) since?: number;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(MAX_PULL) limit?: number;
}

/** Envelope only: each op is validated one by one so a single malformed op is rejected, not the whole batch. */
export class PushDto {
  @IsArray() @ArrayMaxSize(MAX_OPS) @IsObject({ each: true }) ops: Record<string, unknown>[];
}

export class PushOpDto {
  @IsUUID() opId: string;
  @IsIn(ENTITY_NAMES) entity: (typeof ENTITY_NAMES)[number];
  @IsIn(['upsert', 'delete']) op: 'upsert' | 'delete';
  @IsUUID() id: string;
  @IsOptional() @IsObject() data?: Record<string, unknown>;
}
