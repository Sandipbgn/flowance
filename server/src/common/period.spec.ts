import { periodRange } from './period';

describe('periodRange', () => {
  const wed = new Date('2026-12-16T10:00:00Z'); // a Wednesday
  it('daily', () => expect(periodRange('daily', wed)).toEqual({ start: '2026-12-16', end: '2026-12-16' }));
  it('weekly is Mon-Sun', () => expect(periodRange('weekly', wed)).toEqual({ start: '2026-12-14', end: '2026-12-20' }));
  it('weekly Sunday belongs to the week that started Monday', () =>
    expect(periodRange('weekly', new Date('2026-12-20T00:00:00Z'))).toEqual({ start: '2026-12-14', end: '2026-12-20' }));
  it('monthly, including previous month across a year boundary', () => {
    expect(periodRange('monthly', wed)).toEqual({ start: '2026-12-01', end: '2026-12-31' });
    expect(periodRange('monthly', new Date('2026-01-15T00:00:00Z'), -1)).toEqual({ start: '2025-12-01', end: '2025-12-31' });
  });
  it('monthly handles leap-year February', () =>
    expect(periodRange('monthly', new Date('2028-02-10T00:00:00Z'))).toEqual({ start: '2028-02-01', end: '2028-02-29' }));
  it('yearly previous', () => expect(periodRange('yearly', wed, -1)).toEqual({ start: '2025-01-01', end: '2025-12-31' }));
});
