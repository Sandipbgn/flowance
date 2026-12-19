import { transactionWhere } from './transaction-filter';

describe('transactionWhere', () => {
  it('always scopes to the user', () => expect(transactionWhere('u1', {})).toEqual({ userId: 'u1' }));
  it('applies a lone minAmount (previously ignored without maxAmount)', () => {
    const w: any = transactionWhere('u1', { minAmount: 5 });
    expect(w.amount.type).toBe('moreThanOrEqual');
    expect(w.amount.value).toBe(5);
  });
  it('applies a date range and category', () => {
    const w: any = transactionWhere('u1', { category: 'food', startDate: new Date('2026-01-01'), endDate: new Date('2026-01-31') });
    expect(w.category).toBe('food');
    expect(w.date.type).toBe('between');
  });
});
