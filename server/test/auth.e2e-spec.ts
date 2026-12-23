import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { DataSource } from 'typeorm';
import * as request from 'supertest';
import { boot, bearer, PW, register, uniq } from './helpers';

describe('Auth, sessions, users security (e2e)', () => {
  let app: INestApplication;
  const http = () => request(app.getHttpServer());
  const jwt = new JwtService();
  const today = new Date().toISOString().slice(0, 10);
  const login = (email: string, password = PW) => http().post('/auth/login').send({ email, password });
  const events = async (t: string) => (await http().get('/auth/security-events').set(bearer(t)).expect(200)).body as { type: string }[];

  beforeAll(async () => (app = await boot()));
  afterAll(() => app.close());

  it('password policy on register', async () => {
    const email = `${uniq('pol')}@test.dev`;
    const body = (password: string) => ({ email, firstName: 'T', lastName: 'U', password, dataPrivacyConsent: true });
    await http().post('/auth/register').send(body('short1')).expect(400);
    await http().post('/auth/register').send(body('password123')).expect(400); // common
    await http().post('/auth/register').send(body(`x${email.split('@')[0]}x`)).expect(400); // contains email name
    await http().post('/auth/register').send(body('é'.repeat(37))).expect(400); // 74 bytes
    await http().post('/auth/register').send(body(PW)).expect(201);
    await http().post('/auth/register').send(body(PW)).expect(409);
  });

  it('access token claims, pinned algorithm, forged / sid-less tokens rejected', async () => {
    const u = await register(app);
    const d = jwt.decode(u.token, { complete: true }) as any;
    expect(d.header.alg).toBe('HS256');
    expect(d.payload).toMatchObject({ iss: 'flowance', aud: 'flowance-api', sub: u.id });
    expect(d.payload.sid).toBeTruthy();
    const alg_none = `${Buffer.from('{"alg":"none","typ":"JWT"}').toString('base64url')}.${Buffer.from(JSON.stringify({ ...d.payload })).toString('base64url')}.`;
    await http().get('/users/profile').set(bearer(alg_none)).expect(401);
    // right secret but wrong audience / no sid (e.g. an old token or a refresh token)
    const { environment } = require('../src/config/environment.config');
    const sign = (p: object, o: object) => jwt.sign(p, { secret: environment.jwtSecret, expiresIn: '5m', ...o });
    await http().get('/users/profile').set(bearer(sign({ sub: u.id, sid: d.payload.sid }, { issuer: 'flowance', audience: 'other' }))).expect(401);
    await http().get('/users/profile').set(bearer(sign({ sub: u.id }, { issuer: 'flowance', audience: 'flowance-api' }))).expect(401);
    await http().get('/users/profile').set(bearer(u.refreshToken)).expect(401);
    await http().get('/users/profile').set(bearer(u.token)).expect(200);
  });

  it('login: generic failure, per-(email,ip) progressive block with Retry-After, success resets', async () => {
    const u = await register(app);
    await login(`nobody${uniq('x')}@test.dev`).expect(401);
    for (let i = 0; i < 5; i++) await login(u.email, 'wrong-password-1').expect(401);
    const blocked = await login(u.email); // even the right password is refused while blocked
    expect(blocked.status).toBe(429);
    expect(Number(blocked.headers['retry-after'])).toBeGreaterThan(0);
    await login(`other${uniq('x')}@test.dev`).expect(401); // other email not affected
    const ok = await register(app);
    await login(ok.email).expect(201);
    await login(ok.email, 'wrong-password-1').expect(401);
    await login(ok.email).expect(201); // success resets the counter
    expect((await events(ok.token)).map((e) => e.type)).toEqual(expect.arrayContaining(['login_ok', 'login_fail']));
 }, 30000);

  it('refresh rotation, reuse detection revokes the family', async () => {
    const u = await register(app);
    const r1 = (await http().post('/auth/refresh').send({ refreshToken: u.refreshToken }).expect(200)).body;
    expect(r1.refreshToken).not.toBe(u.refreshToken);
    const r2 = (await http().post('/auth/refresh').send({ refreshToken: r1.refreshToken }).expect(200)).body;
    await http().get('/users/profile').set(bearer(r2.token)).expect(200);
    // replay of an already-rotated token: rejected AND the whole session dies
    await http().post('/auth/refresh').send({ refreshToken: u.refreshToken }).expect(401);
    await http().post('/auth/refresh').send({ refreshToken: r2.refreshToken }).expect(401);
    await http().get('/users/profile').set(bearer(r2.token)).expect(401);
    const fresh = (await login(u.email).expect(201)).body;
    expect((await events(fresh.token)).map((e) => e.type)).toContain('refresh_reuse');
  });

  it('parallel refresh with the same token: exactly one wins', async () => {
    const u = await register(app);
    const rs = await Promise.all([1, 2, 3].map(() => http().post('/auth/refresh').send({ refreshToken: u.refreshToken })));
    expect(rs.filter((r) => r.status === 200)).toHaveLength(1);
  });

  it('logout = this device; logout-all = everywhere; sessions list/revoke', async () => {
    const u = await register(app);
    const d2 = (await login(u.email).expect(201)).body;
    const d3 = (await login(u.email).expect(201)).body;
    const list = (await http().get('/auth/sessions').set(bearer(u.token)).expect(200)).body;
    expect(list).toHaveLength(3);
    expect(list.filter((s: any) => s.current)).toHaveLength(1);
    expect(JSON.stringify(list)).not.toMatch(/refreshJtiHash|jti/);
    await http().post('/auth/logout').set(bearer(d2.token)).expect(204);
    await http().get('/users/profile').set(bearer(d2.token)).expect(401);
    await http().post('/auth/refresh').send({ refreshToken: d2.refreshToken }).expect(401);
    await http().get('/users/profile').set(bearer(u.token)).expect(200);
    const sid3 = (jwt.decode(d3.token) as any).sid;
    await http().delete(`/auth/sessions/${sid3}`).set(bearer(u.token)).expect(204);
    await http().delete(`/auth/sessions/${sid3}`).set(bearer(u.token)).expect(404);
    await http().get('/users/profile').set(bearer(d3.token)).expect(401);
    // another user cannot touch my session
    const other = await register(app);
    const mySid = (jwt.decode(u.token) as any).sid;
    await http().delete(`/auth/sessions/${mySid}`).set(bearer(other.token)).expect(404);
    await http().get('/users/profile').set(bearer(u.token)).expect(200);
    await http().post('/auth/logout-all').set(bearer(u.token)).expect(204);
    await http().get('/users/profile').set(bearer(u.token)).expect(401);
    await http().post('/auth/refresh').send({ refreshToken: u.refreshToken }).expect(401);
    const fresh = (await login(u.email).expect(201)).body;
    expect((await events(fresh.token)).map((e) => e.type)).toContain('logout_all');
  });

  it('security events: own only, trimmed user agent, no secrets', async () => {
    const a = await register(app);
    const b = await register(app);
    await http().post('/auth/login').set('User-Agent', 'U'.repeat(500)).send({ email: a.email, password: PW }).expect(201);
    const ea = (await http().get('/auth/security-events').set(bearer(a.token)).expect(200)).body;
    expect(ea[0].type).toBe('login_ok');
    expect(ea[0].userAgent.length).toBe(200);
    expect(JSON.stringify(ea)).not.toMatch(/password|token|userId/i);
    expect(await events(b.token)).toEqual([]);
    await http().get('/auth/security-events').expect(401);
  });

  it('password change: validates, revokes ALL sessions, logs event', async () => {
    const u = await register(app);
    const d2 = (await login(u.email).expect(201)).body;
    const put = (cur: string, nw: string, t = u.token) => http().put('/users/password').set(bearer(t)).send({ currentPassword: cur, newPassword: nw });
    await put('wrong-password', 'Another-Pass-77').expect(401);
    await put(PW, 'password123').expect(400);
    await put(PW, PW).expect(400);
    await put(PW, 'é'.repeat(37)).expect(400);
    await put(PW, `${u.email.split('@')[0]}!!`).expect(400);
    await put(PW, 'Another-Pass-77').expect(200);
    await http().get('/users/profile').set(bearer(u.token)).expect(401);
    await http().get('/users/profile').set(bearer(d2.token)).expect(401);
    await http().post('/auth/refresh').send({ refreshToken: d2.refreshToken }).expect(401);
    await login(u.email).expect(401);
    const n = (await login(u.email, 'Another-Pass-77').expect(201)).body;
    expect((await events(n.token)).map((e) => e.type)).toContain('password_change');
  });

  it('inactive users are rejected on existing tokens, login and refresh', async () => {
    const u = await register(app);
    await app.get(DataSource).query('UPDATE users SET "isActive" = false WHERE id = $1', [u.id]);
    await http().get('/users/profile').set(bearer(u.token)).expect(401);
    await http().post('/auth/refresh').send({ refreshToken: u.refreshToken }).expect(401);
    await login(u.email).expect(401);
  });

  it('profile update: whitelist, unknown fields rejected, email/isActive cannot change', async () => {
    const u = await register(app);
    const put = (b: object) => http().put('/users/profile').set(bearer(u.token)).send(b);
    await put({ email: 'evil@test.dev' }).expect(400);
    await put({ isActive: false }).expect(400);
    await put({ password: 'x', tokenVersion: 5, id: 'z' }).expect(400);
    await put({ profilePicture: 'http://evil/x.png' }).expect(400);
    await put({ phone: 'abc' }).expect(400);
    const r = await put({ firstName: '  New ', phone: '+977 9812345678' }).expect(200);
    expect(r.body).toMatchObject({ firstName: 'New', email: u.email, phone: '+977 9812345678' });
    expect(r.body.password).toBeUndefined();
    await http().put('/users/financial-goals').set(bearer(u.token)).send([1]).expect(400);
    await http().put('/users/financial-goals').set(bearer(u.token)).send({ blob: 'x'.repeat(5000) }).expect(400);
    await http().put('/users/financial-goals').set(bearer(u.token)).send({ savings: 100 }).expect(200);
  });

  it('account delete: needs password, removes everything across tables, token dead', async () => {
    const u = await register(app);
    const o = await register(app);
    const H = bearer(u.token);
    const key = () => ({ 'Idempotency-Key': require('crypto').randomUUID() });
    const acc = (n: string) => http().post('/accounts').set({ ...H, ...key() }).send({ name: n, type: 'bank', openingBalance: 10 }).expect(201);
    const a1 = (await acc('A1')).body;
    const a2 = (await acc('A2')).body;
    await http().post('/expenses').set({ ...H, ...key() }).send({ amount: 5, description: 'd', category: 'food', date: today, accountId: a1.id }).expect(201);
    await http().post('/income').set({ ...H, ...key() }).send({ amount: 5, description: 'd', category: 'salary', date: today, accountId: a1.id }).expect(201);
    await http().post('/transfers').set({ ...H, ...key() }).send({ fromAccountId: a1.id, toAccountId: a2.id, amount: 1, date: today }).expect(201);
    await http().post('/budgets').set({ ...H, ...key() }).send({ amount: 100, category: 'food', month: 1, year: 2030 }).expect(201);
    await http().post('/categories').set({ ...H, ...key() }).send({ name: uniq('Cat'), type: 'expense' }).expect(201);
    await http().delete('/users/account').set(H).send({ password: 'wrong-password' }).expect(401);
    await http().delete('/users/account').set(H).send({ password: PW }).expect(204);
    await http().get('/users/profile').set(H).expect(401);
    await login(u.email).expect(401);
    const ds = app.get(DataSource);
    for (const t of ['expenses', 'incomes', 'transfers', 'budgets', 'accounts', 'categories', 'payment_methods', 'notifications', 'sessions', 'idempotency_keys', 'security_events']) {
      const [{ c }] = await ds.query(`SELECT count(*)::int c FROM ${t} WHERE "userId" = $1`, [u.id]);
      expect([t, c]).toEqual([t, t === 'security_events' ? 1 : 0]); // only the account_delete audit row remains
    }
    const [ev] = await ds.query(`SELECT type, ip, "userAgent" FROM security_events WHERE "userId" = $1`, [u.id]);
    expect(ev).toEqual({ type: 'account_delete', ip: null, userAgent: null });
    const [{ c }] = await ds.query('SELECT count(*)::int c FROM users WHERE id = $1', [u.id]);
    expect(c).toBe(0);
    await http().get('/users/profile').set(bearer(o.token)).expect(200); // other users untouched
  });
});
