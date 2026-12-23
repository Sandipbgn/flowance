import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { configureApp } from '../src/app.setup';

describe('Accounts, transfers, currencies (e2e)', () => {
  let app: INestApplication;
  let a: string, b: string;
  const today = new Date().toISOString().slice(0, 10);
  const http = () => request(app.getHttpServer());
  const H = (t: string) => ({ Authorization: `Bearer ${t}` });
  const reg = async (p: string) =>
    (await http().post('/auth/register').send({ email: `${p}${Date.now()}@test.dev`, firstName: 'T', lastName: 'U', password: 'Tr0ub4dor&3-xyz', dataPrivacyConsent: true }).expect(201)).body.token as string;
  const acct = async (t: string, name: string, openingBalance?: number) =>
    (await http().post('/accounts').set(H(t)).send({ name, type: 'bank', openingBalance }).expect(201)).body;

  beforeAll(async () => {
    app = (await Test.createTestingModule({ imports: [AppModule] }).compile()).createNestApplication();
    configureApp(app);
    await app.init();
    a = await reg('acca');
    b = await reg('accb');
  });
  afterAll(() => app.close());

  it('account CRUD, trimming, validation, case-insensitive unique name', async () => {
    const c = await acct(a, '  Wallet  ', 100.5);
    expect(c).toMatchObject({ name: 'Wallet', type: 'bank', openingBalance: 100.5, balance: 100.5, archived: false });
    await http().post('/accounts').set(H(a)).send({ name: 'WALLET', type: 'cash' }).expect(409);
    await acct(b, 'wallet'); // other user may reuse the name
    await http().post('/accounts').set(H(a)).send({ name: 'x', type: 'bogus' }).expect(400);
    await http().post('/accounts').set(H(a)).send({ name: 'x'.repeat(41), type: 'cash' }).expect(400);
    await http().post('/accounts').set(H(a)).send({ name: 'neg', type: 'cash', openingBalance: -1 }).expect(400);
    await http().post('/accounts').set(H(a)).send({ name: 'big', type: 'cash', openingBalance: 1e12 }).expect(400);
    const other = await acct(a, 'Other');
    await http().put(`/accounts/${other.id}`).set(H(a)).send({ name: 'wallet' }).expect(409);
    const up = await http().put(`/accounts/${c.id}`).set(H(a)).send({ name: 'Main', archived: true }).expect(200);
    expect(up.body).toMatchObject({ name: 'Main', archived: true });
    expect((await http().get('/accounts').set(H(a)).expect(200)).body.map((x) => x.name)).toEqual(['Other', 'Main']);
    await http().delete(`/accounts/${other.id}`).set(H(a)).expect(204);
    await http().delete(`/accounts/${other.id}`).set(H(a)).expect(404);
  });

  it('balance math and transfer rules', async () => {
    const x = await acct(a, 'BalX', 100);
    const y = await acct(a, 'BalY', 0.1);
    const ex = (accountId: string, amount: number, path = 'expenses') =>
      http().post(`/${path}`).set(H(a)).send({ amount, description: 'd', category: path === 'expenses' ? 'food' : 'salary', date: today, accountId }).expect(201);
    await ex(x.id, 30.1);
    await ex(x.id, 50, 'income');
    const t = (await http().post('/transfers').set(H(a)).send({ fromAccountId: x.id, toAccountId: y.id, amount: 20.2, date: today, note: '  hi ' }).expect(201)).body;
    expect(t).toMatchObject({ fromAccountId: x.id, toAccountId: y.id, amount: 20.2, note: 'hi' });
    const bal = async (id: string) => (await http().get('/accounts').set(H(a))).body.find((z) => z.id === id).balance;
    expect(await bal(x.id)).toBe(99.7); // 100 - 30.1 + 50 - 20.2
    expect(await bal(y.id)).toBe(20.3); // 0.1 + 20.2 (decimal-safe)
    const before = (await http().get('/dashboard').set(H(a)).expect(200)).body;
    expect(before.accounts.find((z) => z.id === x.id).balance).toBe(99.7);
    expect(before.totalExpenses).toBe(30.1); // transfers excluded from totals
    expect(before.totalIncome).toBe(50);
    expect((await http().get(`/transfers?accountId=${y.id}`).set(H(a)).expect(200)).body).toHaveLength(1);
    expect((await http().get(`/transfers?from=2000-01-01&to=2000-01-02`).set(H(a)).expect(200)).body).toHaveLength(0);
    await http().put(`/transfers/${t.id}`).set(H(a)).send({ amount: 10 }).expect(200);
    expect(await bal(y.id)).toBe(10.1);
    await http().delete(`/accounts/${x.id}`).set(H(a)).expect(409);
    await http().delete(`/accounts/${y.id}`).set(H(a)).expect(409);
    await http().delete(`/transfers/${t.id}`).set(H(a)).expect(204);
    expect(await bal(y.id)).toBe(0.1);
  });

  it('transfer validation', async () => {
    const x = await acct(a, 'TvX', 5), y = await acct(a, 'TvY', 5), foreign = await acct(b, 'Foreign', 5);
    const post = (body: object) => http().post('/transfers').set(H(a)).send({ date: today, amount: 1, ...body });
    await post({ fromAccountId: x.id, toAccountId: x.id }).expect(400);
    await post({ fromAccountId: x.id, toAccountId: '11111111-1111-4111-8111-111111111111' }).expect(400);
    await post({ fromAccountId: x.id, toAccountId: foreign.id }).expect(400);
    await post({ fromAccountId: foreign.id, toAccountId: y.id }).expect(400);
    for (const amount of [0, -5, 1_000_000_001, 1.234]) await post({ fromAccountId: x.id, toAccountId: y.id, amount }).expect(400);
    await post({ fromAccountId: x.id, toAccountId: y.id, note: 'n'.repeat(1001) }).expect(400);
    // accountId on expenses / income must be the caller's own
    for (const p of ['expenses', 'income'])
      await http().post(`/${p}`).set(H(a)).send({ amount: 1, description: 'd', category: p === 'expenses' ? 'food' : 'salary', date: today, accountId: foreign.id }).expect(400);
  });

  it('cross-user isolation', async () => {
    const x = await acct(a, 'IsoX'), y = await acct(a, 'IsoY');
    const t = (await http().post('/transfers').set(H(a)).send({ fromAccountId: x.id, toAccountId: y.id, amount: 1, date: today }).expect(201)).body;
    await http().put(`/accounts/${x.id}`).set(H(b)).send({ name: 'hack' }).expect(404);
    await http().delete(`/accounts/${x.id}`).set(H(b)).expect(404);
    await http().put(`/transfers/${t.id}`).set(H(b)).send({ amount: 9 }).expect(404);
    await http().delete(`/transfers/${t.id}`).set(H(b)).expect(404);
    expect((await http().get('/accounts').set(H(b))).body.some((z) => z.id === x.id)).toBe(false);
    expect((await http().get('/transfers').set(H(b))).body).toEqual([]);
    expect((await http().get('/dashboard').set(H(b))).body.accounts.some((z) => z.id === x.id)).toBe(false);
    await http().get('/accounts').expect(401);
    await http().get('/transfers').expect(401);
  });

  it('currencies list, preference validation, profile phone', async () => {
    const list = (await http().get('/meta/currencies').set(H(a)).expect(200)).body;
    expect(list).toHaveLength(22);
    expect(list.find((c) => c.code === 'JPY')).toMatchObject({ symbol: '¥', decimals: 0 });
    await http().put('/users/preferences').set(H(a)).send({ currency: 'XYZ' }).expect(400);
    await http().put('/users/preferences').set(H(a)).send({ currency: 'usd' }).expect(400);
    await http().put('/users/preferences').set(H(a)).send({ currency: 'GBP' }).expect(200);
    const p = await http().put('/users/profile').set(H(a)).send({ phone: ' +977 9812345678 ' }).expect(200);
    expect(p.body.phone).toBe('+977 9812345678');
    await http().put('/users/profile').set(H(a)).send({ phone: 'abc' }).expect(400);
    await http().put('/users/profile').set(H(a)).send({ phone: '1'.repeat(21) }).expect(400);
    expect((await http().put('/users/profile').set(H(a)).send({ phone: '' }).expect(200)).body.phone).toBeNull();
  });
});
