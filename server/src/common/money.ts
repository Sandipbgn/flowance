/** Money is summed in Postgres numeric and arrives as text; derived values go through integer cents (exact below 2^53). */
export const toCents = (v: string | number | null | undefined) => Math.round(Number(v ?? 0) * 100);
export const fromCents = (c: number) => c / 100;
/** a / b as a percentage rounded to 2dp (0 when b is 0). */
export const percent = (aCents: number, bCents: number) => (bCents > 0 ? Math.round((aCents * 10000) / bCents) / 100 : 0);
export const escapeLike = (s: string) => s.replace(/[\\%_]/g, '\\$&');
