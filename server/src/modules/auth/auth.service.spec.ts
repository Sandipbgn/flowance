import { HttpException, UnauthorizedException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { AuthService } from './auth.service';
import { environment, parseCorsOrigins, toSeconds } from '../../config/environment.config';
import { LoginThrottle, LOGIN_FREE_FAILURES } from '../../common/security/login-throttle';
import { passwordProblem } from '../../common/security/password-policy';
import { throttleKey } from '../../common/security/user-throttler.guard';
import { canonical, fingerprint } from '../../common/idempotency/idempotency.service';

describe('AuthService.refresh', () => {
  const jwt = new JwtService({});
  const user = { id: 'u1', email: 'a@b.c', firstName: 'A', lastName: 'B', isActive: true, isEmailVerified: false };
  const repo = (u: unknown) => ({ findOne: async () => u }) as any;
  const sessions = { rotate: async () => ({ result: 'ok', jti: 'j2' }) } as any;
  const events = { record: async () => undefined } as any;
  const svc = (u: unknown, s = sessions) => new AuthService(repo(u), jwt, s, events, new LoginThrottle());
  const claims = { issuer: environment.jwtIssuer, audience: environment.jwtRefreshAudience, algorithm: 'HS256' as const, expiresIn: '1h' };
  const rt = (extra = {}, secret = environment.jwtRefreshSecret, o = claims) => jwt.sign({ sub: 'u1', sid: 's1', jti: 'j1', ...extra }, { secret, ...o });

  it('exchanges a valid refresh token for new tokens', async () => {
    const res = await svc(user).refresh(rt());
    expect(res.token && res.refreshToken).toBeTruthy();
  });
  it('rejects access token, wrong aud/iss/alg, garbage, inactive users, missing sid', async () => {
    const at = jwt.sign({ sub: 'u1', sid: 's1', jti: 'j' }, { secret: environment.jwtSecret, expiresIn: '1h' });
    await expect(svc(user).refresh(at)).rejects.toThrow(UnauthorizedException);
    await expect(svc(user).refresh('garbage')).rejects.toThrow(UnauthorizedException);
    await expect(svc(user).refresh(rt({}, environment.jwtRefreshSecret, { ...claims, audience: 'x' }))).rejects.toThrow(UnauthorizedException);
    await expect(svc(user).refresh(rt({}, environment.jwtRefreshSecret, { ...claims, issuer: 'x' }))).rejects.toThrow(UnauthorizedException);
    await expect(svc(user).refresh(rt({}, environment.jwtRefreshSecret, { ...claims, algorithm: 'HS512' as never }))).rejects.toThrow(UnauthorizedException);
    await expect(svc({ ...user, isActive: false }).refresh(rt())).rejects.toThrow(UnauthorizedException);
    await expect(svc(user).refresh(rt({ sid: undefined }))).rejects.toThrow(UnauthorizedException);
  });
  it('401 on reuse', async () => {
    await expect(svc(user, { rotate: async () => ({ result: 'reuse' }) }).refresh(rt())).rejects.toThrow(UnauthorizedException);
  });
});

describe('password policy', () => {
  it('enforces length, 72 BYTES, common list, email name', () => {
    expect(passwordProblem('short1', 'a@b.c')).toMatch(/8/);
    expect(passwordProblem('é'.repeat(37))).toMatch(/72 bytes/); // 74 bytes, 37 chars
    expect(passwordProblem('a'.repeat(72))).toBeNull();
    expect(passwordProblem('Password123')).toMatch(/common/);
    expect(passwordProblem('xxJohnSmithxx1', 'john.smith@mail.com')).toBeNull(); // local part is "john.smith"
    expect(passwordProblem('my-john.smith-pw', 'john.smith@mail.com')).toMatch(/email/);
    expect(passwordProblem('correct horse battery', 'a@b.c')).toBeNull();
  });
});

describe('LoginThrottle', () => {
  it('blocks after N failures with growing delay, per (email, ip), resets on success', () => {
    const t = new LoginThrottle();
    for (let i = 0; i < LOGIN_FREE_FAILURES - 1; i++) t.fail('a@b.c', '1.1.1.1', 0);
    expect(() => t.check('a@b.c', '1.1.1.1', 1)).not.toThrow();
    t.fail('a@b.c', '1.1.1.1', 0);
    expect(() => t.check('a@b.c', '1.1.1.1', 1000)).toThrow(HttpException);
    expect(() => t.check('a@b.c', '2.2.2.2', 1000)).not.toThrow(); // other IP unaffected
    expect(() => t.check('a@b.c', '1.1.1.1', 31_000)).not.toThrow(); // 30 s elapsed
    t.fail('a@b.c', '1.1.1.1', 31_000); // 6th failure → 60 s
    expect(() => t.check('a@b.c', '1.1.1.1', 60_000)).toThrow();
    expect(() => t.check('a@b.c', '1.1.1.1', 92_000)).not.toThrow();
    t.success('a@b.c', '1.1.1.1');
    t.fail('a@b.c', '1.1.1.1', 100_000);
    expect(() => t.check('a@b.c', '1.1.1.1', 100_001)).not.toThrow();
  });
});

describe('throttleKey', () => {
  const jwt = new JwtService({});
  const sign = (o: object, secret = environment.jwtSecret) =>
    jwt.sign({ sub: 'u9', ...o }, { secret, issuer: environment.jwtIssuer, audience: environment.jwtAudience, expiresIn: '1m' });
  it('uses the user id for a valid token, IP otherwise (never an unverified sub)', () => {
    expect(throttleKey({ ip: '9.9.9.9', headers: { authorization: `Bearer ${sign({})}` } })).toBe('u:u9');
    expect(throttleKey({ ip: '9.9.9.9', headers: { authorization: `Bearer ${sign({}, 'wrong-secret')}` } })).toBe('ip:9.9.9.9');
    expect(throttleKey({ ip: '9.9.9.9', headers: { authorization: 'Bearer nonsense' } })).toBe('ip:9.9.9.9');
    expect(throttleKey({ ip: '9.9.9.9', headers: {} })).toBe('ip:9.9.9.9');
  });
});

describe('idempotency fingerprint', () => {
  it('ignores key order, detects changes', () => {
    expect(canonical({ b: 1, a: [2, { d: 1, c: 2 }] })).toBe(canonical({ a: [2, { c: 2, d: 1 }], b: 1 }));
    expect(fingerprint('POST', '/x', { a: 1 })).toBe(fingerprint('POST', '/x', { a: 1 }));
    expect(fingerprint('POST', '/x', { a: 1 })).not.toBe(fingerprint('POST', '/x', { a: 2 }));
    expect(fingerprint('POST', '/x', { a: 1 })).not.toBe(fingerprint('POST', '/y', { a: 1 }));
  });
});

describe('config parsing', () => {
  it('CORS origins: bare origins only, no wildcard, https in prod', () => {
    expect(parseCorsOrigins('https://a.com, http://localhost:8081', false)).toEqual(['https://a.com', 'http://localhost:8081']);
    expect(() => parseCorsOrigins('*', false)).toThrow();
    expect(() => parseCorsOrigins('https://*.a.com', false)).toThrow();
    expect(() => parseCorsOrigins('https://a.com/path', false)).toThrow();
    expect(() => parseCorsOrigins('a.com', false)).toThrow();
    expect(() => parseCorsOrigins('http://a.com', true)).toThrow();
    expect(parseCorsOrigins(undefined, true)).toEqual([]);
  });
  it('durations', () => {
    expect(toSeconds('15m')).toBe(900);
    expect(toSeconds('30d')).toBe(2592000);
    expect(() => toSeconds('soon')).toThrow();
  });
});
