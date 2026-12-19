export type Period = 'daily' | 'weekly' | 'monthly' | 'yearly';
export interface Range { start: string; end: string } // inclusive, YYYY-MM-DD (UTC)

export const iso = (d: Date) => d.toISOString().slice(0, 10);
const utc = (y: number, m: number, d: number) => new Date(Date.UTC(y, m, d));

export function monthRange(year: number, month: number): Range {
  return { start: iso(utc(year, month - 1, 1)), end: iso(utc(year, month, 0)) };
}

/** Range of the daily/weekly(Mon-Sun)/monthly/yearly period containing `ref`, shifted by `offset` periods. */
export function periodRange(period: Period, ref: Date, offset = 0): Range {
  const y = ref.getUTCFullYear(), m = ref.getUTCMonth(), d = ref.getUTCDate();
  switch (period) {
    case 'daily': {
      const day = iso(utc(y, m, d + offset));
      return { start: day, end: day };
    }
    case 'weekly': {
      const mondayShift = (ref.getUTCDay() + 6) % 7;
      const start = utc(y, m, d - mondayShift + offset * 7);
      return { start: iso(start), end: iso(utc(y, m, d - mondayShift + offset * 7 + 6)) };
    }
    case 'monthly':
      return { start: iso(utc(y, m + offset, 1)), end: iso(utc(y, m + offset + 1, 0)) };
    case 'yearly':
      return { start: `${y + offset}-01-01`, end: `${y + offset}-12-31` };
  }
}
