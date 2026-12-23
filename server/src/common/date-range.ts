import { BadRequestException } from '@nestjs/common';

const MAX_DAYS = 366 * 5 + 1; // 5 years

/** Both ends optional ('YYYY-MM-DD' strings). Rejects reversed ranges and spans over 5 years. */
export function assertRange(start?: string | null, end?: string | null, what = 'date range') {
  if (!start || !end) return;
  if (end < start) throw new BadRequestException(`${what}: end must not be before start`);
  if ((Date.parse(end) - Date.parse(start)) / 86_400_000 > MAX_DAYS) throw new BadRequestException(`${what} must not exceed 5 years`);
}
