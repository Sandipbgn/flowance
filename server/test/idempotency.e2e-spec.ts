import { INestApplication } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { DataSource } from 'typeorm';
import * as request from 'supertest';
import { IdempotencyService } from '../src/common/idempotency/idempotency.service';
import { boot, bearer, register } from './helpers';

describe('Idempotency-Key (e2e)', () => {
  let app: INestApplication;
  let a: string, b: string;
  const http = () => request(app.getHttpServer());
  const today = new Date().toISOString().slice(0, 10);
  const exp = (t: string, key: string | undefined, amount = 5) => {
    const r = http().post('/expenses').set(bearer(t)).send({ amount, description: 'd', category: 'food', date: today });
    return key ? r.set('Idempotency-Key', key) : r;
  };
  const count = async (t: string) => (await http().get('/expenses').set(bearer(t)).expect(200)).body;
  const total = (body: any) => (Array.isArray(body) ? body : (body.data ?? body.items ?? [])).length;

  beforeAll(async () => {
    app = await boot();
    a = (await register(app)).token;
    b = (await register(app)).token;
  });
  afterAll(() => app.close());

  it('same key + same body replays the first response; one row only', async () => {
    const k = randomUUID();
    const r1 = await exp(a, k).expect(201);
    const r2 = await exp(a, k).expect(201);
    expect(r2.headers['idempotent-replayed']).toBe('true');
    expect(r1.headers['idempotent-replayed']).toBeUndefined();
    expect(r2.body.id).toBe(r1.body.id);
    expect(total(await count(a))).toBe(1);
  });

  it('same key + different body → 422; key reuse by another user is independent', async () => {
    const k = randomUUID();
    await exp(a, k, 7).expect(201);
    await exp(a, k, 8).expect(422);
    const rb = await exp(b, k, 8).expect(201); // per-user scope
    expect(rb.headers['idempotent-replayed']).toBeUndefined();
  });

  it('key order in the body does not matter; different path with same key → 422', async () => {
    const k = randomUUID();
    const body = { amount: 3, description: 'x', category: 'food', date: today };
    await http().post('/expenses').set(bearer(a)).set('Idempotency-Key', k).send(body).expect(201);
    await http().post('/expenses').set(bearer(a)).set('Idempotency-Key', k).send({ date: today, category: 'food', description: 'x', amount: 3 }).expect(201);
    await http().post('/income').set(bearer(a)).set('Idempotency-Key', k).send({ ...body, category: 'salary' }).expect(422);
  });

  it('invalid key format → 400; no key → not deduplicated (old clients)', async () => {
    await exp(a, 'not-a-uuid').expect(400);
    await exp(a, 'x'.repeat(65)).expect(400);
    const before = total(await count(a));
    await exp(a, undefined).expect(201);
    await exp(a, undefined).expect(201);
    expect(total(await count(a))).toBe(before + 2);
  });

  it('concurrent duplicates: only one runs; others 409 or replay', async () => {
    const k = randomUUID();
    const before = total(await count(a));
    const rs = await Promise.all([1, 2, 3, 4, 5].map(() => exp(a, k, 11)));
    const ok = rs.filter((r) => r.status === 201);
    expect(ok.length).toBeGreaterThanOrEqual(1);
    expect(rs.every((r) => r.status === 201 || r.status === 409)).toBe(true);
    expect(new Set(ok.map((r) => r.body.id)).size).toBe(1);
    expect(total(await count(a))).toBe(before + 1);
  });

  it('deterministic 4xx is cached and replayed; money moves once for transfers', async () => {
    const k = randomUUID();
    const bad = () => http().post('/expenses').set(bearer(a)).set('Idempotency-Key', k).send({ amount: -1 });
    const f1 = await bad().expect(400);
    const f2 = await bad().expect(400);
    expect(f2.headers['idempotent-replayed']).toBe('true');
    expect({ ...f2.body, requestId: 0 }).toEqual({ ...f1.body, requestId: 0 }); // requestId is per request

    const acc = async (name: string) => (await http().post('/accounts').set(bearer(a)).send({ name, type: 'bank', openingBalance: 100 }).expect(201)).body;
    const x = await acc('IdX');
    const y = await acc('IdY');
    const tk = randomUUID();
    const tr = () => http().post('/transfers').set(bearer(a)).set('Idempotency-Key', tk).send({ fromAccountId: x.id, toAccountId: y.id, amount: 40, date: today }).expect(201);
    const t1 = await tr();
    const t2 = await tr();
    expect(t2.body.id).toBe(t1.body.id);
    const bal = (await http().get('/accounts').set(bearer(a))).body.find((z: any) => z.id === x.id).balance;
    expect(bal).toBe(60);
  });

  it('replayed bodies never contain excluded fields; purge removes expired rows', async () => {
    const ds = app.get(DataSource);
    const k = randomUUID();
    await exp(a, k).expect(201);
    const [row] = await ds.query('SELECT "responseBody"::text AS b FROM idempotency_keys WHERE key = $1', [k]);
    expect(row.b).not.toMatch(/password/i);
    await ds.query(`UPDATE idempotency_keys SET "expiresAt" = now() - interval '1 minute' WHERE key = $1`, [k]);
    await app.get(IdempotencyService).purge();
    const rows = await ds.query('SELECT 1 FROM idempotency_keys WHERE key = $1', [k]);
    expect(rows).toHaveLength(0);
  });

  it('a stuck in_progress claim is reclaimable after 60s; a fresh one gives 409', async () => {
    const ds = app.get(DataSource);
    const k = randomUUID();
    await exp(a, k, 21).expect(201);
    await ds.query(`UPDATE idempotency_keys SET state = 'in_progress' WHERE key = $1`, [k]);
    await exp(a, k, 21).expect(409);
    await ds.query(`UPDATE idempotency_keys SET "createdAt" = now() - interval '5 minutes' WHERE key = $1`, [k]);
    await exp(a, k, 21).expect(201);
  });

  it('password change honours the key', async () => {
    const u = await register(app);
    const k = randomUUID();
    const put = () => http().put('/users/password').set(bearer(u.token)).set('Idempotency-Key', k).send({ currentPassword: 'Tr0ub4dor&3-horse', newPassword: 'Another-Pass-77' });
    await put().expect(200);
    // Without the key this retry would be 401 (token revoked); the guard runs first, so it still is.
    await put().expect(401);
  });
});
