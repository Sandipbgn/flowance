import { BadRequestException } from '@nestjs/common';
import { transactionWhere } from './transaction-filter';

describe('transactionWhere', () => {
  it('always scopes to the user', () => expect(transactionWhere('u1', {})).toEqual({ userId: 'u1' }));
  it('applies a lone minAmount (previously ignored without maxAmount)', () => {
    const w: any = transactionWhere('u1', { minAmount: 5 });
    expect(w.amount.type).toBe('moreThanOrEqual');
    expect(w.amount.value).toBe(5);
  });
  it('applies a date range and category', () => {
    const w: any = transactionWhere('u1', { category: 'food', startDate: '2026-01-01', endDate: '2026-01-31' });
    expect(w.category).toBe('food');
    expect(w.date.type).toBe('between');
  });
  it('escapes LIKE wildcards in searchTerm', () => {
    const w: any = transactionWhere('u1', { searchTerm: '50%_\\' });
    expect(w.description.value).toBe('%50\\%\\_\\\\%');
  });
  it('rejects reversed and >5y ranges', () => {
    expect(() => transactionWhere('u1', { startDate: '2026-02-01', endDate: '2026-01-01' })).toThrow(BadRequestException);
    expect(() => transactionWhere('u1', { startDate: '2020-01-01', endDate: '2026-01-02' })).toThrow(BadRequestException);
    expect(() => transactionWhere('u1', { startDate: '2021-01-01', endDate: '2026-01-01' })).not.toThrow();
  });
});
