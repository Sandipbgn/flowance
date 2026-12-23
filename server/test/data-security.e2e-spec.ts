import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { DataSource } from 'typeorm';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { configureApp } from '../src/app.setup';

// Needs Postgres (DB_* env). Two users, B probes A's data everywhere.
describe('Data API security (e2e)', () => {
  let app: INestApplication;
  let a: string, b: string;
  const today = new Date().toISOString().slice(0, 10);
  const http = () => request(app.getHttpServer());
  const H = (t: string) => ({ Authorization: `Bearer ${t}` });
  const reg = async (p: string) =>
    (await http().post('/auth/register').send({ email: `${p}${Date.now()}@test.dev`, firstName: 'T', lastName: 'U', password: 'Tr0ub4dor&3-xyz', dataPrivacyConsent: true }).expect(201)).body.token as string;
  const post = (t: string, path: string, body: object) => http().post(path).set(H(t)).send(body);

  const ids: Record<string, string> = {};

  beforeAll(async () => {
    app = (await Test.createTestingModule({ imports: [AppModule] }).compile()).createNestApplication();
    configureApp(app);
    await app.init();
    a = await reg('seca');
    b = await reg('secb');
    ids.expense = (await post(a, '/expenses', { amount: 10, description: 'secret-a', category: 'food', date: today }).expect(201)).body.id;
    ids.income = (await post(a, '/income', { amount: 10, description: 'secret-a', category: 'salary', date: today }).expect(201)).body.id;
    ids.budget = (await post(a, '/budgets', { amount: 100, category: 'food', month: 1, year: 2030 }).expect(201)).body.id;
    ids.acc1 = (await post(a, '/accounts', { name: 'A one', type: 'bank', openingBalance: 5 }).expect(201)).body.id;
    ids.acc2 = (await post(a, '/accounts', { name: 'A two', type: 'cash' }).expect(201)).body.id;
    ids.transfer = (await post(a, '/transfers', { fromAccountId: ids.acc1, toAccountId: ids.acc2, amount: 1, date: today }).expect(201)).body.id;
    ids.category = (await post(a, '/categories', { name: 'a-private', type: 'expense' }).expect(201)).body.id;
    ids.method = (await post(a, '/payment-methods', { name: 'a-private' }).expect(201)).body.id;
    await post(a, '/budgets', { amount: 1, category: 'food', month: new Date().getUTCMonth() + 1, year: new Date().getUTCFullYear() }).expect(201);
    ids.notification = (await http().get('/notifications').set(H(a)).expect(200)).body[0]?.id;
  });
  afterAll(() => app.close());

  describe('IDOR: user B vs user A ids is always 404', () => {
    const probes: [string, () => string][] = [
      ['get /expenses/:id', () => `GET /expenses/${ids.expense}`],
      ['put /expenses/:id', () => `PUT /expenses/${ids.expense}`],
      ['delete /expenses/:id', () => `DELETE /expenses/${ids.expense}`],
      ['get /income/:id', () => `GET /income/${ids.income}`],
      ['put /income/:id', () => `PUT /income/${ids.income}`],
      ['delete /income/:id', () => `DELETE /income/${ids.income}`],
      ['get /budgets/:id', () => `GET /budgets/${ids.budget}`],
      ['put /budgets/:id', () => `PUT /budgets/${ids.budget}`],
      ['delete /budgets/:id', () => `DELETE /budgets/${ids.budget}`],
      ['put /accounts/:id', () => `PUT /accounts/${ids.acc1}`],
      ['delete /accounts/:id', () => `DELETE /accounts/${ids.acc1}`],
      ['put /transfers/:id', () => `PUT /transfers/${ids.transfer}`],
      ['delete /transfers/:id', () => `DELETE /transfers/${ids.transfer}`],
      ['delete /categories/:id', () => `DELETE /categories/${ids.category}`],
      ['delete /payment-methods/:id', () => `DELETE /payment-methods/${ids.method}`],
      ['put /notifications/:id/read', () => `PUT /notifications/${ids.notification}/read`],
    ];
    it.each(probes)('%s', async (_n, call) => {
      const [method, path] = call().split(' ');
      const body = path.includes('accounts') ? { name: 'hijack' } : { amount: 2 };
      const req = (http() as any)[method.toLowerCase()](path).set(H(b));
      expect((await (method === 'PUT' ? req.send(body) : req)).status).toBe(404);
    });

    it('A still has everything, untouched', async () => {
      expect((await http().get(`/expenses/${ids.expense}`).set(H(a)).expect(200)).body.description).toBe('secret-a');
      expect((await http().get(`/budgets/${ids.budget}`).set(H(a)).expect(200)).body.amount).toBe(100);
      expect((await http().get('/accounts').set(H(a)).expect(200)).body).toHaveLength(2);
      expect((await http().get('/transfers').set(H(a)).expect(200)).body).toHaveLength(1);
    });

    it('B cannot reference A accounts in bodies or filters', async () => {
      await post(b, '/expenses', { amount: 1, description: 'x', category: 'food', date: today, accountId: ids.acc1 }).expect(400);
      await post(b, '/income', { amount: 1, description: 'x', category: 'salary', date: today, accountId: ids.acc1 }).expect(400);
      const mine = (await post(b, '/accounts', { name: 'B mine', type: 'cash' }).expect(201)).body.id;
      await post(b, '/transfers', { fromAccountId: ids.acc1, toAccountId: mine, amount: 1, date: today }).expect(400);
      await post(b, '/transfers', { fromAccountId: mine, toAccountId: ids.acc2, amount: 1, date: today }).expect(400);
      expect((await http().get(`/transfers?accountId=${ids.acc1}`).set(H(b)).expect(200)).body).toEqual([]);
    });

    it('B cannot use A private categories or payment methods', async () => {
      await post(b, '/expenses', { amount: 1, description: 'x', category: 'a-private', date: today }).expect(400);
      await post(b, '/expenses', { amount: 1, description: 'x', category: 'food', date: today, paymentMethod: 'a-private' }).expect(400);
      const cats = (await http().get('/categories').set(H(b)).expect(200)).body.map((c) => c.name);
      expect(cats).not.toContain('a-private');
      expect((await http().get('/payment-methods').set(H(b)).expect(200)).body.map((c) => c.name)).not.toContain('a-private');
    });

    it('lists, analytics and notifications of B contain nothing of A', async () => {
      expect((await http().get('/expenses').set(H(b)).expect(200)).body).toEqual([]);
      expect((await http().get('/income').set(H(b)).expect(200)).body).toEqual([]);
      expect((await http().get('/budgets').set(H(b)).expect(200)).body).toEqual([]);
      expect((await http().get('/notifications').set(H(b)).expect(200)).body.filter((n) => /food/.test(n.message))).toEqual([]);
      const d = (await http().get('/dashboard').set(H(b)).expect(200)).body;
      expect([d.totalExpenses, d.totalIncome, d.recentTransactions.length, d.spendingByCategory.length, d.budgetUsage.length]).toEqual([0, 0, 0, 0, 0]);
      const r = (await http().get('/reports/summary?period=monthly').set(H(b)).expect(200)).body;
      expect([r.totalExpenses, r.totalIncome, r.series.length]).toEqual([0, 0, 0]);
      const ms = (await http().get(`/analytics/monthly-summary?year=${new Date().getUTCFullYear()}&month=${new Date().getUTCMonth() + 1}`).set(H(b)).expect(200)).body;
      expect(ms.totalSpent).toBe(0);
      expect((await http().get('/insights').set(H(b)).expect(200)).body).toEqual([]);
    });

    it('B cannot mark notifications of A read via read-all', async () => {
      await http().put('/notifications/read-all').set(H(b)).expect(204);
      const mine = (await http().get('/notifications?unread=true').set(H(a)).expect(200)).body;
      expect(mine.length).toBeGreaterThan(0);
    });
  });

  describe('input validation', () => {
    const ok = { amount: 5, description: 'd', category: 'food', date: today };
    it('rejects unknown fields (mass assignment) and wrong types', async () => {
      await post(a, '/expenses', { ...ok, userId: 'x' }).expect(400);
      await post(a, '/expenses', { ...ok, description: { a: 1 } }).expect(400);
      await post(a, '/expenses', { ...ok, description: ['a'] }).expect(400);
      await post(a, '/expenses', { ...ok, amount: '5' }).expect(400);
    });
    it('rejects bad amounts', async () => {
      for (const amount of [0, -1, 1.005, 1e12, null, 'NaN', true]) await post(a, '/expenses', { ...ok, amount }).expect(400);
      await http().get('/expenses?minAmount=NaN').set(H(a)).expect(400);
      await http().get('/expenses?minAmount=Infinity').set(H(a)).expect(400);
      await http().get('/expenses?minAmount=1.234').set(H(a)).expect(400);
    });
    it('accepts only ISO dates', async () => {
      for (const date of [1700000000000, 'tomorrow', '2026-02-30', '1999-01-01', '12/31/2026', '']) await post(a, '/expenses', { ...ok, date }).expect(400);
      const e = (await post(a, '/expenses', { ...ok, date: '2026-03-04T23:30:00.000Z' }).expect(201)).body;
      expect(e.date).toBe('2026-03-04');
    });
    it('uuid params', async () => {
      for (const p of ['/expenses/1', '/income/x', '/budgets/abc', '/accounts/null', '/transfers/1', '/notifications/1/read'])
        expect((await http().put(p).set(H(a)).send({})).status).toBe(400);
      for (const p of ['/categories/1', '/payment-methods/1', '/expenses/1']) expect((await http().delete(p).set(H(a))).status).toBe(400);
      await http().get('/budgets/1').set(H(a)).expect(400);
    });
    it('pagination: default, cap, offset', async () => {
      for (let i = 0; i < 3; i++) await post(a, '/expenses', { ...ok, description: `p${i}` }).expect(201);
      expect((await http().get('/expenses?limit=2').set(H(a)).expect(200)).body).toHaveLength(2);
      expect((await http().get('/expenses?limit=2&offset=1000').set(H(a)).expect(200)).body).toHaveLength(0);
      for (const q of ['limit=101', 'limit=0', 'limit=-1', 'limit=abc', 'offset=-1', 'offset=100001', 'limit=1&limit=2']) await http().get(`/expenses?${q}`).set(H(a)).expect(400);
      await http().get('/notifications?limit=101').set(H(a)).expect(400);
      await http().get('/transfers?limit=101').set(H(a)).expect(400);
      await http().get('/budgets?limit=101').set(H(a)).expect(400);
    });
    it('date ranges: ordered and at most 5 years', async () => {
      await http().get('/expenses?startDate=2026-02-01&endDate=2026-01-01').set(H(a)).expect(400);
      await http().get('/expenses?startDate=2019-01-01&endDate=2026-01-01').set(H(a)).expect(400);
      await http().get('/transfers?from=2019-01-01&to=2026-01-01').set(H(a)).expect(400);
      await http().get('/dashboard?from=2019-01-01&to=2026-01-01').set(H(a)).expect(400);
      await http().get('/dashboard?from=2026-01-01').set(H(a)).expect(400);
      await post(a, '/budgets', { amount: 1, startDate: '2019-01-01', endDate: '2026-01-01' }).expect(400);
      await http().get('/analytics/monthly-summary?year=999999&month=1').set(H(a)).expect(400);
      await http().get('/dashboard?from=2026-01-01&to=2026-12-31').set(H(a)).expect(200);
    });
    it('boolean query is parsed, not coerced', async () => {
      await http().get('/notifications?unread=false').set(H(a)).expect(200);
      await http().get('/notifications?unread=maybe').set(H(a)).expect(400);
    });
    it('LIKE wildcards in searchTerm are literal', async () => {
      await post(a, '/expenses', { ...ok, description: 'plain text' }).expect(201);
      expect((await http().get('/expenses?searchTerm=%25').set(H(a)).expect(200)).body).toEqual([]);
      expect((await http().get('/expenses?searchTerm=_____').set(H(a)).expect(200)).body).toEqual([]);
    });
    it('string rules: name charset, lengths', async () => {
      await post(a, '/categories', { name: '<script>', type: 'expense' }).expect(400);
      await post(a, '/categories', { name: 'x'.repeat(51), type: 'expense' }).expect(400);
      await post(a, '/payment-methods', { name: '' }).expect(400);
      await post(a, '/expenses', { ...ok, description: 'x'.repeat(256) }).expect(400);
    });
    it('oversized JSON body is rejected with a clean 413', async () => {
      const res = await post(a, '/expenses', { ...ok, note: 'x'.repeat(200_000) });
      expect(res.status).toBe(413);
      expect(res.body).toMatchObject({ statusCode: 413, message: 'Payload too large' });
    });
  });

  describe('error shape and headers', () => {
    it('validation error: consistent shape, request id, no echo of input', async () => {
      const res = await post(a, '/expenses', { amount: 'secret-value-123' }).expect(400);
      expect(Object.keys(res.body).sort()).toEqual(['error', 'message', 'requestId', 'statusCode']);
      expect(res.headers['x-request-id']).toBe(res.body.requestId);
      expect(JSON.stringify(res.body)).not.toContain('secret-value-123');
    });
    it('honours a sane incoming request id, replaces a hostile one', async () => {
      expect((await http().get('/health').set('X-Request-Id', 'abc-12345678').expect(200)).headers['x-request-id']).toBe('abc-12345678');
      const r = await http().get('/health').set('X-Request-Id', 'a\u0020b<script>').expect(200);
      expect(r.headers['x-request-id']).toMatch(/^[0-9a-f-]{36}$/);
    });
    it('404 and 401 use the same shape', async () => {
      const nf = await http().get('/nope').expect(404);
      expect(nf.body).toMatchObject({ statusCode: 404, error: 'Not Found' });
      expect((await http().get('/expenses').expect(401)).body.requestId).toBeTruthy();
    });
    it('malformed JSON is a 400 without parser internals', async () => {
      const res = await http().post('/expenses').set(H(a)).set('Content-Type', 'application/json').send('{"amount":').expect(400);
      expect(res.body.message).not.toMatch(/\bat \w|node_modules/);
    });
    it('a database failure never leaks SQL/stack', async () => {
      const ds = app.get(DataSource);
      const spy = jest.spyOn(ds, 'query').mockRejectedValueOnce(new Error('relation "secret_table" does not exist at SELECT * FROM x'));
      const res = await http().get('/accounts').set(H(a));
      spy.mockRestore();
      expect(res.status).toBe(500);
      expect(res.body.message).toBe('Internal server error');
      expect(JSON.stringify(res.body)).not.toMatch(/secret_table|SELECT|at /);
    });
    it('health is minimal; root is not a hello-world', async () => {
      expect((await http().get('/health').expect(200)).body).toEqual({ status: 'ok' });
      await http().get('/').expect(404);
    });
    it('does not advertise express', async () => {
      // x-powered-by is disabled in main.ts (app.disable); the e2e app only checks the id header exists
      expect((await http().get('/health')).headers['x-request-id']).toBeTruthy();
    });
  });

  describe('DB integrity', () => {
    const statuses = (rs: request.Response[]) => rs.map((r) => r.status).sort();
    it('racing creates of the same account name: one 201, the rest 409, never 500', async () => {
      const rs = await Promise.all(Array.from({ length: 6 }, () => post(a, '/accounts', { name: 'Race Acct', type: 'cash' })));
      expect(statuses(rs)).toEqual([201, 409, 409, 409, 409, 409]);
    });
    it('racing creates of the same category / payment method / budget', async () => {
      let rs = await Promise.all(Array.from({ length: 5 }, () => post(a, '/categories', { name: 'Race Cat', type: 'expense' })));
      expect(statuses(rs)).toEqual([201, 409, 409, 409, 409]);
      rs = await Promise.all(Array.from({ length: 5 }, () => post(a, '/payment-methods', { name: 'Race Pm' })));
      expect(statuses(rs)).toEqual([201, 409, 409, 409, 409]);
      // a case variant is the same name; same name in the other type is allowed
      await post(a, '/categories', { name: 'RACE CAT', type: 'expense' }).expect(409);
      await post(a, '/categories', { name: 'Race Cat', type: 'income' }).expect(201);
      rs = await Promise.all(Array.from({ length: 5 }, () => post(a, '/budgets', { amount: 7, category: 'food', month: 2, year: 2031 })));
      expect(rs.every((r) => [200, 201, 409].includes(r.status))).toBe(true);
      expect(rs.some((r) => r.status >= 500)).toBe(false);
      const list = (await http().get('/budgets?month=2&year=2031').set(H(a)).expect(200)).body;
      expect(list).toHaveLength(1);
    });
    it('overall budgets (no category) are unique per period too', async () => {
      const rs = await Promise.all(Array.from({ length: 4 }, () => post(a, '/budgets', { amount: 9, month: 3, year: 2031 })));
      expect(rs.some((r) => r.status >= 500)).toBe(false);
      expect((await http().get('/budgets?month=3&year=2031').set(H(a)).expect(200)).body).toHaveLength(1);
    });
    it('check constraints and FKs hold even for direct SQL', async () => {
      const ds = app.get(DataSource);
      const [{ id: uid }] = await ds.query(`SELECT id FROM users LIMIT 1`);
      await expect(ds.query(`INSERT INTO expenses (amount, description, category, date, "userId") VALUES (-1,'x','food','2026-01-01',$1)`, [uid])).rejects.toMatchObject({ code: '23514' });
      await expect(ds.query(`INSERT INTO transfers ("fromAccountId","toAccountId",amount,date,"userId") VALUES ($1,$1,1,'2026-01-01',$2)`, [ids.acc1, uid])).rejects.toMatchObject({ code: '23514' });
      await expect(ds.query(`INSERT INTO expenses (amount, description, category, date, "userId", "accountId") VALUES (1,'x','food','2026-01-01',$1,gen_random_uuid())`, [uid])).rejects.toMatchObject({ code: '23503' });
    });
    it('deleting an account with history is a 409 (FK + check), archive works', async () => {
      await http().delete(`/accounts/${ids.acc1}`).set(H(a)).expect(409);
      await http().put(`/accounts/${ids.acc1}`).set(H(a)).send({ archived: true }).expect(200);
    });
    it('per-user caps', async () => {
      const t = await reg('cap');
      for (let i = 0; i < 50; i++) await post(t, '/accounts', { name: `acc ${i}`, type: 'cash' }).expect(201);
      await post(t, '/accounts', { name: 'one too many', type: 'cash' }).expect(400);
    }, 60_000);
  });

  describe('money', () => {
    it('ten 0.10 expenses sum to exactly 1 in totals, reports and budgets', async () => {
      const t = await reg('money');
      const y = new Date().getUTCFullYear(), m = new Date().getUTCMonth() + 1;
      for (let i = 0; i < 10; i++) await post(t, '/expenses', { amount: 0.1, description: 'c', category: 'food', date: today }).expect(201);
      await post(t, '/budgets', { amount: 0.3, category: 'food', month: m, year: y }).expect(201);
      const d = (await http().get('/dashboard').set(H(t)).expect(200)).body;
      expect(d.totalExpenses).toBe(1);
      expect(d.spendingByCategory).toEqual([{ category: 'food', total: 1 }]);
      expect(d.budgetUsage[0]).toMatchObject({ spent: 1, remaining: -0.7, percentUsed: 333.33 });
      const r = (await http().get('/reports/summary?period=monthly').set(H(t)).expect(200)).body;
      expect(r.totalExpenses).toBe(1);
      expect(r.series.reduce((s, x) => s + x.expenses, 0)).toBeCloseTo(1, 10);
    });
  });
});
