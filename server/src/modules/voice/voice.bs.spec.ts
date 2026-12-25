import {
  adToBs,
  bsDaysInMonth,
  bsToAd,
  BS_MAX_YEAR,
  BS_MIN_YEAR,
  ymdIso,
} from './voice.bs';

const bsIso = (y: number, m: number, d: number) => {
  const a = bsToAd({ y, m, d });
  return a && ymdIso(a);
};
const adIso = (y: number, m: number, d: number) => {
  const b = adToBs({ y, m, d });
  return b && ymdIso(b);
};

describe('BS <-> AD (nepali-date-converter data)', () => {
  it.each([
    [[2081, 1, 1], '2024-04-13'],
    [[2082, 1, 1], '2025-04-14'],
    [[2083, 1, 1], '2026-04-14'],
    [[2083, 8, 15], '2026-12-01'],
    [[2083, 9, 10], '2026-12-25'],
    [[2000, 1, 1], '1943-04-14'],
  ])('BS %j = AD %s and back', ([y, m, d], ad) => {
    expect(bsIso(y, m, d)).toBe(ad);
    expect(adIso(+ad.slice(0, 4), +ad.slice(5, 7), +ad.slice(8))).toBe(
      ymdIso({ y, m, d }),
    );
  });

  it("today's 2026-12-25 round-trips", () => {
    expect(adIso(2026, 12, 25)).toBe('2083-09-10');
    expect(bsIso(2083, 9, 10)).toBe('2026-12-25');
  });

  it('month edges and year rollover', () => {
    expect(bsDaysInMonth(2083, 3)).toBe(32);
    expect(bsIso(2083, 3, 32)).not.toBeNull();
    expect(bsDaysInMonth(2083, 8)).toBe(29); // Mangsir 2083
    expect(bsIso(2083, 8, 29)).not.toBeNull();
    expect(bsIso(2083, 8, 30)).toBeNull();
    expect(bsIso(2083, 4, 32)).toBeNull();
    expect(adIso(2026, 4, 13)).toBe('2082-12-30'); // last BS day of 2082
    expect(adIso(2026, 4, 14)).toBe('2083-01-01');
    expect(adIso(2026, 12, 31)).toBe('2083-09-16');
    expect(adIso(2027, 1, 1)).toBe('2083-09-17');
    expect(bsIso(2083, 12, 30)).toBe('2027-04-13');
    expect(bsIso(2084, 1, 1)).toBe('2027-04-14');
    expect(bsIso(2083, 0, 1)).toBeNull();
    expect(bsIso(2083, 13, 1)).toBeNull();
  });

  it('out of range is null, not a throw', () => {
    expect(bsIso(1999, 1, 1)).toBeNull();
    expect(bsIso(BS_MAX_YEAR + 1, 1, 1)).toBeNull();
    expect(adIso(1943, 4, 13)).toBeNull();
    expect(adIso(2100, 1, 1)).toBeNull();
  });

  it('covers BS 2070..2090 and every day round-trips in order (no gaps, no repeats)', () => {
    let prev = '';
    for (let y = BS_MIN_YEAR; y <= BS_MAX_YEAR; y++) {
      for (let m = 1; m <= 12; m++) {
        const n = bsDaysInMonth(y, m)!;
        expect(n).toBeGreaterThanOrEqual(29);
        expect(n).toBeLessThanOrEqual(32);
        for (let d = 1; d <= n; d++) {
          const ad = bsToAd({ y, m, d })!;
          expect(ymdIso(adToBs(ad)!)).toBe(ymdIso({ y, m, d }));
          const iso = ymdIso(ad);
          expect(iso > prev).toBe(true);
          prev = iso;
        }
      }
    }
  });

  it('agrees with the package itself (run in Nepal time, where its Date API is correct) on every day', () => {
    const prevTz = process.env.TZ;
    process.env.TZ = 'Asia/Kathmandu';
    try {
      const pkg = require('nepali-date-converter');
      const N = pkg.NepaliDate;
      for (let y = BS_MIN_YEAR; y <= BS_MAX_YEAR; y += 1) {
        for (let m = 1; m <= 12; m++) {
          for (const d of [1, bsDaysInMonth(y, m)!]) {
            const j: Date = new N(y, m - 1, d).toJsDate();
            const iso = `${j.getFullYear()}-${String(j.getMonth() + 1).padStart(2, '0')}-${String(j.getDate()).padStart(2, '0')}`;
            expect(bsIso(y, m, d)).toBe(iso);
          }
        }
      }
    } finally {
      if (prevTz === undefined) delete process.env.TZ;
      else process.env.TZ = prevTz;
    }
  });

  it('does not depend on the host timezone', () => {
    const prevTz = process.env.TZ;
    try {
      for (const tz of [
        'UTC',
        'Pacific/Kiritimati',
        'America/Los_Angeles',
        'Asia/Kathmandu',
      ]) {
        process.env.TZ = tz;
        expect(bsIso(2083, 8, 15)).toBe('2026-12-01');
        expect(adIso(2026, 12, 25)).toBe('2083-09-10');
      }
    } finally {
      if (prevTz === undefined) delete process.env.TZ;
      else process.env.TZ = prevTz;
    }
  });
});
