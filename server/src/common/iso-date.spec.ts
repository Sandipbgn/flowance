import { toDay } from './dto/iso-date';
import { fromCents, percent, toCents } from './money';

describe('toDay', () => {
  it('accepts date and datetime, rejects the rest', () => {
    expect(toDay('2026-03-04')).toBe('2026-03-04');
    expect(toDay('2026-03-04T23:30:00.000Z')).toBe('2026-03-04');
    for (const bad of ['2026-02-30', '1999-01-01', '2201-01-01', '12345', 'tomorrow', '', null, 1700000000000, '2026-3-4'])
      expect(toDay(bad)).toBeNull();
  });
});

describe('money', () => {
  it('sums exactly via cents', () => expect(fromCents(toCents('0.1') + toCents('0.2'))).toBe(0.3));
  it('percent', () => {
    expect(percent(toCents(33.33), toCents(100))).toBe(33.33);
    expect(percent(5, 0)).toBe(0);
  });
});
