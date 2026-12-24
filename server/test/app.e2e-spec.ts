import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { configureApp, setupSwagger } from '../src/app.setup';

// Needs Postgres (see DB_* env vars / docker-compose). Run: npm run test:e2e
describe('Flowance API (e2e)', () => {
  let app: INestApplication;
  const email = `a${Date.now()}@test.dev`;
  const pw = 'Tr0ub4dor&3-xyz';
  let token: string, refreshToken: string, other: string;
  const auth = (t = token) => ({ Authorization: `Bearer ${t}` });
  const today = new Date().toISOString().slice(0, 10);
  const now = new Date();

  const register = (e: string) =>
    request(app.getHttpServer()).post('/auth/register')
      .send({ email: e, firstName: 'T', lastName: 'U', password: pw, dataPrivacyConsent: true });

  beforeAll(async () => {
    const mod = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = mod.createNestApplication();
    configureApp(app);
    setupSwagger(app);
    await app.init();
  });
  afterAll(() => app.close());

  describe('auth & validation', () => {
    it('rejects invalid registration body', () =>
      register('not-an-email').expect(400));
    it('registers, hashes password, returns tokens', async () => {
      const res = await register(email).expect(201);
      token = res.body.token; refreshToken = res.body.refreshToken;
      expect(token && refreshToken).toBeTruthy();
      expect(res.body.user.password).toBeUndefined();
    });
    it('409 on duplicate email', () => register(email).expect(409));
    it('401 on wrong password / 201 on right one', async () => {
      await request(app.getHttpServer()).post('/auth/login').send({ email, password: 'wrongwrong' }).expect(401);
      await request(app.getHttpServer()).post('/auth/login').send({ email, password: pw }).expect(201);
    });
    it('refresh issues new tokens; access token is not a refresh token', async () => {
      await request(app.getHttpServer()).post('/auth/refresh').send({ refreshToken }).expect(200);
      await request(app.getHttpServer()).post('/auth/refresh').send({ refreshToken: token }).expect(401);
    });
    it('protected routes need a JWT', async () => {
      for (const p of ['/expenses', '/income', '/budgets', '/dashboard', '/users/profile', '/categories'])
        await request(app.getHttpServer()).get(p).expect(401);
    });
    it('profile update does not break the password (hash not re-hashed)', async () => {
      await request(app.getHttpServer()).put('/users/profile').set(auth()).send({ firstName: 'New' }).expect(200);
      await request(app.getHttpServer()).post('/auth/login').send({ email, password: pw }).expect(201);
    });
    it('email is case-insensitive, and over-long input is rejected', async () => {
      await request(app.getHttpServer()).post('/auth/login').send({ email: email.toUpperCase(), password: pw }).expect(201);
      await request(app.getHttpServer()).post('/auth/register')
        .send({ email: `b${Date.now()}@test.dev`, firstName: 'T', lastName: 'U', password: 'x'.repeat(73), dataPrivacyConsent: true }).expect(400);
      await request(app.getHttpServer()).post('/expenses').set(auth())
        .send({ amount: 1e12, description: 'huge', category: 'food', date: today }).expect(400);
    });
    it('logout revokes every access and refresh token', async () => {
      const e = `c${Date.now()}@test.dev`;
      const r = await register(e).expect(201);
      const a = { Authorization: `Bearer ${r.body.token}` };
      await request(app.getHttpServer()).get('/users/profile').set(a).expect(200);
      await request(app.getHttpServer()).post('/auth/logout').set(a).expect(204);
      await request(app.getHttpServer()).get('/users/profile').set(a).expect(401);
      await request(app.getHttpServer()).post('/auth/refresh').send({ refreshToken: r.body.refreshToken }).expect(401);
      // logging in again works and gives a fresh, valid session
      const again = await request(app.getHttpServer()).post('/auth/login').send({ email: e, password: pw }).expect(201);
      await request(app.getHttpServer()).get('/users/profile').set({ Authorization: `Bearer ${again.body.token}` }).expect(200);
    });
    it('changing the password signs out older sessions', async () => {
      const e = `d${Date.now()}@test.dev`;
      const r = await register(e).expect(201);
      const a = { Authorization: `Bearer ${r.body.token}` };
      await request(app.getHttpServer()).put('/users/password').set(a).send({ currentPassword: pw, newPassword: 'newpassword456' }).expect(200);
      await request(app.getHttpServer()).get('/users/profile').set(a).expect(401);
    });
  });

  describe('catalog', () => {
    it('lists defaults and creates custom category', async () => {
      const list = await request(app.getHttpServer()).get('/categories?type=expense').set(auth()).expect(200);
      expect(list.body.map((c) => c.name)).toContain('food');
      await request(app.getHttpServer()).post('/categories').set(auth()).send({ name: 'Pets', type: 'expense' }).expect(201);
      await request(app.getHttpServer()).post('/categories').set(auth()).send({ name: 'food', type: 'expense' }).expect(201); // shadows the default (how a default gets reordered)
      await request(app.getHttpServer()).post('/categories').set(auth()).send({ name: 'Food', type: 'expense' }).expect(409);
      await request(app.getHttpServer()).get('/payment-methods').set(auth()).expect(200);
    });
  });

  describe('expenses & income', () => {
    let expenseId: string;
    it('validates amount, category, id format', async () => {
      const bad = { amount: -5, description: 'x', category: 'food', date: today };
      await request(app.getHttpServer()).post('/expenses').set(auth()).send(bad).expect(400);
      await request(app.getHttpServer()).post('/expenses').set(auth()).send({ ...bad, amount: 5, category: 'nope' }).expect(400);
      await request(app.getHttpServer()).post('/expenses').set(auth()).send({ ...bad, amount: 5, date: 'garbage' }).expect(400);
      await request(app.getHttpServer()).get('/expenses/not-a-uuid').set(auth()).expect(400);
    });
    it('CRUD + filter', async () => {
      const mk = (amount: number, category: string) =>
        request(app.getHttpServer()).post('/expenses').set(auth())
          .send({ amount, description: 'lunch', category, date: today, paymentMethod: 'cash', note: 'n' });
      expenseId = (await mk(40, 'food').expect(201)).body.id;
      await mk(60, 'pets').expect(201);
      const list = await request(app.getHttpServer()).get('/expenses?category=food&minAmount=10').set(auth()).expect(200);
      expect(list.body).toHaveLength(1);
      await request(app.getHttpServer()).put(`/expenses/${expenseId}`).set(auth()).send({ amount: 50 }).expect(200);
      const got = await request(app.getHttpServer()).get(`/expenses/${expenseId}`).set(auth()).expect(200);
      expect(got.body.amount).toBe(50);
    });
    it('is isolated per user', async () => {
      other = (await register(`b${Date.now()}@test.dev`).expect(201)).body.token;
      await request(app.getHttpServer()).get(`/expenses/${expenseId}`).set(auth(other)).expect(404);
      await request(app.getHttpServer()).delete(`/expenses/${expenseId}`).set(auth(other)).expect(404);
      expect((await request(app.getHttpServer()).get('/expenses').set(auth(other))).body).toHaveLength(0);
    });
    it('client-supplied id makes sync idempotent and cannot hijack another user\'s row', async () => {
      const id = '7b0c5f6e-4f55-4a52-9d1c-111111111111';
      const body = { id, amount: 7, description: 'sync', category: 'food', date: today };
      const a = await request(app.getHttpServer()).post('/expenses').set(auth()).send(body).expect(201);
      expect(a.body.id).toBe(id);
      const b = await request(app.getHttpServer()).post('/expenses').set(auth()).send({ ...body, amount: 9 }).expect(201);
      expect(b.body).toMatchObject({ id, amount: 9 });
      await request(app.getHttpServer()).post('/expenses').set(auth(other)).send(body).expect(409);
      await request(app.getHttpServer()).delete(`/expenses/${id}`).set(auth()).expect(204);
    });
    it('income CRUD', async () => {
      const res = await request(app.getHttpServer()).post('/income').set(auth())
        .send({ amount: 1000, description: 'pay', category: 'salary', date: today, receivingMethod: 'bank transfer' }).expect(201);
      await request(app.getHttpServer()).put(`/income/${res.body.id}`).set(auth()).send({ amount: 1200 }).expect(200);
      await request(app.getHttpServer()).post('/income').set(auth())
        .send({ amount: 1, description: 'x', category: 'food', date: today }).expect(400); // expense category
      expect((await request(app.getHttpServer()).get('/income?minAmount=500').set(auth())).body).toHaveLength(1);
    });
  });

  describe('budgets, dashboard, reports, insights', () => {
    it('budget computes spent / remaining / percentUsed and /budgets/:id is routable', async () => {
      const res = await request(app.getHttpServer()).post('/budgets').set(auth())
        .send({ amount: 100, category: 'food', month: now.getUTCMonth() + 1, year: now.getUTCFullYear() }).expect(201);
      expect(res.body).toMatchObject({ spent: 50, remaining: 50, percentUsed: 50 });
      await request(app.getHttpServer()).get(`/budgets/${res.body.id}`).set(auth()).expect(200);
      await request(app.getHttpServer()).post('/budgets').set(auth())
        .send({ amount: 100, category: 'pets', month: 13, year: 2026 }).expect(400);
      await request(app.getHttpServer()).post('/budgets').set(auth())
        .send({ amount: 70, category: 'pets', month: now.getUTCMonth() + 1, year: now.getUTCFullYear() }).expect(201);
    });
    it('dashboard', async () => {
      const { body } = await request(app.getHttpServer()).get('/dashboard').set(auth()).expect(200);
      expect(body).toMatchObject({ totalIncome: 1200, totalExpenses: 110, netBalance: 1090 });
      expect(body.recentTransactions).toHaveLength(3);
      expect(body.spendingByCategory[0]).toEqual({ category: 'pets', total: 60 });
      expect(body.budgetUsage).toHaveLength(2);
    });
    it('reports for each period + validation', async () => {
      for (const period of ['daily', 'weekly', 'monthly', 'yearly']) {
        const { body } = await request(app.getHttpServer()).get(`/reports/summary?period=${period}`).set(auth()).expect(200);
        expect(body.totalExpenses).toBe(110);
        expect(body.previous.totalExpenses).toBe(0);
      }
      await request(app.getHttpServer()).get('/reports/summary?period=hourly').set(auth()).expect(400);
    });
    it('custom-period budget: range validation, usage, dedupe', async () => {
      const mk = (b: object) => request(app.getHttpServer()).post('/budgets').set(auth()).send({ amount: 500, ...b });
      await mk({ startDate: '2026-12-20', endDate: '2026-12-01' }).expect(400);
      await mk({ startDate: '2026-12-01' }).expect(400);
      await mk({}).expect(400);
      const from = `${today.slice(0, 8)}01`;
      const a = await mk({ startDate: from, endDate: today }).expect(201);
      expect(a.body).toMatchObject({ category: null, spent: 110, remaining: 390, startDate: from, endDate: today });
      const b = await mk({ startDate: from, endDate: today, amount: 600 }).expect(201); // same period → updated, not duplicated
      expect(b.body.id).toBe(a.body.id);
      const month = await request(app.getHttpServer()).get(`/budgets?month=${now.getUTCMonth() + 1}&year=${now.getUTCFullYear()}`).set(auth());
      expect(month.body.map((x) => x.id)).toContain(a.body.id);
    });
    it('insights', async () => {
      const { body } = await request(app.getHttpServer()).get('/insights').set(auth()).expect(200);
      expect(body.map((i) => i.type)).toEqual(expect.arrayContaining(['top_category', 'average_daily_spending', 'budget_near_limit']));
    });
    it('notifications are stored, idempotent, and can be marked read', async () => {
      const first = await request(app.getHttpServer()).get('/notifications').set(auth()).expect(200);
      expect(first.body.map((i) => i.type)).toEqual(expect.arrayContaining(['budget_near_limit', 'summary_reminder']));
      const again = await request(app.getHttpServer()).get('/notifications').set(auth());
      expect(again.body).toHaveLength(first.body.length);
      const id = first.body[0].id;
      const read = await request(app.getHttpServer()).put(`/notifications/${id}/read`).set(auth()).expect(200);
      expect(read.body.readAt).toBeTruthy();
      expect((await request(app.getHttpServer()).get('/notifications?unread=true').set(auth())).body).toHaveLength(first.body.length - 1);
      await request(app.getHttpServer()).put('/notifications/read-all').set(auth()).expect(204);
      expect((await request(app.getHttpServer()).get('/notifications?unread=true').set(auth())).body).toHaveLength(0);
      await request(app.getHttpServer()).put(`/notifications/${id}/read`).set(auth(other)).expect(404); // not yours
    });
    it('legacy /analytics/monthly-summary', () =>
      request(app.getHttpServer()).get(`/analytics/monthly-summary?year=${now.getUTCFullYear()}&month=${now.getUTCMonth() + 1}`)
        .set(auth()).expect(200));
  });

  describe('preferences, docs, account deletion', () => {
    it('preferences default, update, validate, and silence notifications', async () => {
      expect((await request(app.getHttpServer()).get('/users/preferences').set(auth())).body.currency).toBe('NPR');
      await request(app.getHttpServer()).put('/users/preferences').set(auth()).send({ theme: 'neon' }).expect(400);
      const res = await request(app.getHttpServer()).put('/users/preferences').set(auth())
        .send({ currency: 'EUR', notifications: { budgetAlerts: false, summaryReminders: false } }).expect(200);
      expect(res.body).toMatchObject({ currency: 'EUR', theme: 'system' });
      // turning both toggles off means a user with fresh data gets no new notifications
      const fresh = (await register(`c${Date.now()}@test.dev`).expect(201)).body.token;
      await request(app.getHttpServer()).put('/users/preferences').set(auth(fresh)).send({ notifications: { budgetAlerts: false, summaryReminders: false } }).expect(200);
      expect((await request(app.getHttpServer()).get('/notifications').set(auth(fresh))).body).toEqual([]);
    });
    it('swagger json lists the routes', async () => {
      const { body } = await request(app.getHttpServer()).get('/api/docs-json').expect(200);
      expect(Object.keys(body.paths)).toEqual(expect.arrayContaining(['/auth/login', '/expenses', '/income', '/budgets', '/dashboard', '/reports/summary', '/notifications', '/notifications/read-all']));
    });
    it('delete account needs the password, then removes the user and data', async () => {
      await request(app.getHttpServer()).delete('/users/account').set(auth()).send({ password: 'wrongwrong' }).expect(401);
      await request(app.getHttpServer()).delete('/users/account').set(auth()).send({ password: pw }).expect(204);
      await request(app.getHttpServer()).post('/auth/login').send({ email, password: pw }).expect(401);
      await request(app.getHttpServer()).get('/expenses').set(auth()).expect(401);
    });
  });
});
