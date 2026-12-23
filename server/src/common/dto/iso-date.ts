import { applyDecorators } from '@nestjs/common';
import { Transform } from 'class-transformer';
import { IsString, registerDecorator, ValidationOptions } from 'class-validator';

const ISO = /^(\d{4})-(\d{2})-(\d{2})(?:T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,9})?)?(?:Z|[+-]\d{2}:?\d{2})?)?$/;
export const MIN_YEAR = 2000, MAX_YEAR = 2200;

/** 'YYYY-MM-DD' or a full ISO-8601 datetime -> 'YYYY-MM-DD'; null if not a real calendar day in 2000..2200. */
export function toDay(v: unknown): string | null {
  const m = typeof v === 'string' ? ISO.exec(v) : null;
  if (!m) return null;
  const [y, mo, d] = [+m[1], +m[2], +m[3]];
  const t = new Date(Date.UTC(y, mo - 1, d));
  if (y < MIN_YEAR || y > MAX_YEAR || t.getUTCFullYear() !== y || t.getUTCMonth() !== mo - 1 || t.getUTCDate() !== d) return null;
  return `${m[1]}-${m[2]}-${m[3]}`;
}

/** ISO calendar date only (no epoch numbers, no free text); the value becomes a 'YYYY-MM-DD' string. */
export function IsoDate(options?: ValidationOptions) {
  return applyDecorators(
    Transform(({ value }) => (typeof value === 'string' ? (toDay(value) ?? value) : value)),
    IsString(options),
    (target: object, key: string | symbol) =>
      registerDecorator({
        name: 'isoDate',
        target: target.constructor,
        propertyName: key as string,
        options: { message: `${String(key)} must be an ISO date (YYYY-MM-DD) between ${MIN_YEAR} and ${MAX_YEAR}`, ...options },
        validator: { validate: (v: unknown) => typeof v === 'string' && toDay(v) === v },
      }),
  );
}
