// The package's typings for `require()` consumers are unusable here; only its month-length data is used (runtime-verified shape).
const dateConfigMap = (
  require('nepali-date-converter') as {
    dateConfigMap: Record<string, Record<string, number>>;
  }
).dateConfigMap;

/**
 * BS <-> AD by day counting over the package's month-length data (BS 2000..2090). The package's own Date-based API reads the HOST timezone
 * (wrong answers on a server not in UTC/NPT), so it is not used for conversion; only the data is. One anchor constant, proven in tests
 * against known pairs and against the package itself under Asia/Kathmandu.
 */
export const BS_MIN_YEAR = 2000;
export const BS_MAX_YEAR = 2090;
const ANCHOR_MS = Date.UTC(1943, 3, 14); // = BS 2000-01-01
const DAY = 86_400_000;

export interface Ymd {
  y: number;
  m: number;
  d: number;
} // m is 1..12

const pad = (n: number, w = 2) => String(n).padStart(w, '0');
export const ymdIso = ({ y, m, d }: Ymd) => `${pad(y, 4)}-${pad(m)}-${pad(d)}`;
export const parseIso = (s: string): Ymd => ({
  y: +s.slice(0, 4),
  m: +s.slice(5, 7),
  d: +s.slice(8, 10),
});

export const adDaysInMonth = (y: number, m: number) =>
  new Date(Date.UTC(y, m, 0)).getUTCDate();

/** Days in a BS month, or null outside the supported range. */
export function bsDaysInMonth(y: number, m: number): number | null {
  const months = dateConfigMap[String(y)];
  const n = months && Object.values(months)[m - 1];
  return typeof n === 'number' ? n : null;
}

const YEAR_DAYS: Record<number, number> = {};
const yearDays = (y: number) =>
  (YEAR_DAYS[y] ??= Object.values(dateConfigMap[String(y)]).reduce(
    (a, b) => a + b,
    0,
  ));

/** AD (Gregorian) -> BS; null when outside the supported range. */
export function adToBs(ad: Ymd): Ymd | null {
  let left = Math.round((Date.UTC(ad.y, ad.m - 1, ad.d) - ANCHOR_MS) / DAY);
  if (left < 0) return null;
  let y = BS_MIN_YEAR;
  while (y <= BS_MAX_YEAR && left >= yearDays(y)) left -= yearDays(y++);
  if (y > BS_MAX_YEAR) return null;
  let m = 1;
  while (left >= bsDaysInMonth(y, m)!) left -= bsDaysInMonth(y, m++)!;
  return { y, m, d: left + 1 };
}

/** BS -> AD; null if the BS date does not exist (e.g. day 32 of a 31-day month) or is out of range. */
export function bsToAd(bs: Ymd): Ymd | null {
  const dim = bsDaysInMonth(bs.y, bs.m);
  if (dim === null || bs.d < 1 || bs.d > dim) return null;
  let days = bs.d - 1;
  for (let y = BS_MIN_YEAR; y < bs.y; y++) days += yearDays(y);
  for (let m = 1; m < bs.m; m++) days += bsDaysInMonth(bs.y, m)!;
  const u = new Date(ANCHOR_MS + days * DAY);
  return { y: u.getUTCFullYear(), m: u.getUTCMonth() + 1, d: u.getUTCDate() };
}
