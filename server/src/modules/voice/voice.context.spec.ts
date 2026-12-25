import { todayInRange } from './voice.service';

const NOW = Date.parse('2026-12-25T12:00:00Z');

describe('todayInRange', () => {
  it.each([
    ['today', '2026-12-25', true],
    ['yesterday', '2026-12-24', true],
    ['30 days back', '2026-11-25', true],
    ['31 days back', '2026-11-24', false],
    ['one day ahead (clock slack)', '2026-12-26', true],
    ['two days ahead', '2026-12-27', false],
  ])('%s', (_n, today, ok) => {
    expect(todayInRange(today, 0, NOW)).toBe(ok);
  });

  it('uses the phone\'s local day', () => {
    const lateUtc = Date.parse('2026-12-25T23:00:00Z'); // already the 26th in Nepal
    expect(todayInRange('2026-12-26', 345, lateUtc)).toBe(true);
    expect(todayInRange('2026-12-28', 345, lateUtc)).toBe(false);
  });
});
