import { BadRequestException } from '@nestjs/common';
import { BudgetsService } from './budgets.service';

describe('BudgetsService.resolvePeriod', () => {
  const resolve = (dto: object) => (new BudgetsService(null as any, null as any, null as any) as any).resolvePeriod(dto);

  it('expands month + year to the full month', () =>
    expect(resolve({ month: 2, year: 2028 })).toEqual({ month: 2, year: 2028, startDate: '2028-02-01', endDate: '2028-02-29' }));
  it('accepts a custom range', () =>
    expect(resolve({ startDate: '2026-12-15', endDate: '2027-01-14' })).toMatchObject({ month: 12, year: 2026, endDate: '2027-01-14' }));
  it('rejects end before start', () => expect(() => resolve({ startDate: '2026-12-15', endDate: '2026-12-01' })).toThrow(BadRequestException));
  it('rejects half a range', () => expect(() => resolve({ startDate: '2026-12-15' })).toThrow(BadRequestException));
  it('rejects no period at all', () => expect(() => resolve({})).toThrow(BadRequestException));
});
