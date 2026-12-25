import { CircuitBreaker, VoiceBusyException, VoiceGate, VoiceIdempotency, VoiceMetrics } from './voice.gate';
import { UserRateLimiter } from './voice.rate-limit';
import { VoiceResult } from './voice.types';

const clock = (start = Date.parse('2026-12-25T10:00:00Z')) => {
  const c = { t: start, now: () => c.t, tick: (ms: number) => (c.t += ms) };
  return c;
};
const result = (n = 1): VoiceResult => ({ transcript: 'secret words', languages: [], warnings: [], drafts: Array.from({ length: n }, () => ({}) as any) });
const code = (e: any) => e.getResponse().code;

describe('CircuitBreaker', () => {
  it('opens after 5 consecutive failures, fast-fails 60 s, then lets exactly one probe through', () => {
    const c = clock();
    const b = new CircuitBreaker(c.now);
    for (let i = 0; i < 4; i++) {
      expect(b.beforeCall()).toBeNull();
      b.failure();
    }
    expect(b.state).toBe('closed');
    b.beforeCall();
    b.failure();
    expect(b.state).toBe('open');
    expect(b.beforeCall()).toBeCloseTo(60, 0);
    c.tick(59_000);
    expect(b.beforeCall()).toBeCloseTo(1, 0);
    c.tick(1_001);
    expect(b.beforeCall()).toBeNull(); // the probe
    expect(b.state).toBe('half-open');
    expect(b.beforeCall()).not.toBeNull(); // second caller during the probe is refused
  });
  it('probe success closes, probe failure re-opens for another 60 s', () => {
    const c = clock();
    const b = new CircuitBreaker(c.now);
    const trip = () => {
      for (let i = 0; i < 5; i++) (b.beforeCall(), b.failure());
    };
    trip();
    c.tick(61_000);
    b.beforeCall();
    b.failure();
    expect(b.state).toBe('open');
    expect(b.beforeCall()).toBeCloseTo(60, 0);
    c.tick(61_000);
    b.beforeCall();
    b.success();
    expect(b.state).toBe('closed');
    expect(b.beforeCall()).toBeNull();
  });
  it('a success resets the consecutive count', () => {
    const b = new CircuitBreaker(clock().now);
    for (let i = 0; i < 4; i++) (b.beforeCall(), b.failure());
    b.success();
    for (let i = 0; i < 4; i++) (b.beforeCall(), b.failure());
    expect(b.state).toBe('closed');
  });
  it('peek never changes state', () => {
    const c = clock();
    const b = new CircuitBreaker(c.now);
    for (let i = 0; i < 5; i++) (b.beforeCall(), b.failure());
    c.tick(61_000);
    expect(b.peek()).toBeNull();
    expect(b.state).toBe('open');
  });
});

describe('VoiceGate', () => {
  const gate = (o: Partial<VoiceGate['limits']> = {}) => {
    const c = clock();
    const g = new VoiceGate();
    g.now = c.now;
    g.breaker.now = c.now;
    Object.assign(g.limits, o);
    return { g, c };
  };
  const refused = (g: VoiceGate) => {
    try {
      g.admit();
    } catch (e: any) {
      return e;
    }
  };

  it('concurrency cap: over it is 503 VOICE_BUSY + retryAfter; releasing frees a slot (double release is harmless)', () => {
    const { g } = gate({ maxConcurrent: 2 });
    const r1 = g.admit();
    g.admit();
    const e = refused(g);
    expect(e).toBeInstanceOf(VoiceBusyException);
    expect(e.getStatus()).toBe(503);
    expect(code(e)).toBe('VOICE_BUSY');
    expect(e.retryAfter).toBeGreaterThan(0);
    r1();
    r1();
    expect(g.inFlight).toBe(1);
    expect(refused(g)).toBeUndefined();
  });
  it('daily budget: spent budget is VOICE_BUSY until the next UTC day, retryAfter = time to midnight', () => {
    const { g, c } = gate({ dailyBudget: 2, maxConcurrent: 10 });
    g.admit()();
    g.admit()();
    const e = refused(g);
    expect(code(e)).toBe('VOICE_BUSY');
    expect(e.retryAfter).toBe(14 * 3600); // 10:00Z -> 24:00Z
    c.tick(14 * 3600_000 + 1000);
    expect(refused(g)).toBeUndefined();
    expect(g.used).toBe(1);
  });
  it('an open breaker refuses before spending budget or a slot', () => {
    const { g } = gate({ dailyBudget: 1 });
    for (let i = 0; i < 5; i++) (g.breaker.beforeCall(), g.breaker.failure());
    const e = refused(g);
    expect(code(e)).toBe('VOICE_BUSY');
    expect(g.used).toBe(0);
    expect(g.inFlight).toBe(0);
  });
});

describe('UserRateLimiter (minute / hour / day)', () => {
  const l = { perMin: 2, perHour: 4, perDay: 6 };
  it('per minute, with the wait until the oldest hit leaves the window', () => {
    const c = clock();
    const r = new UserRateLimiter(c.now);
    expect(r.check('u', l)).toBeNull();
    c.tick(10_000);
    expect(r.check('u', l)).toBeNull();
    expect(r.check('u', l)).toBe(50);
    expect(r.check('other', l)).toBeNull();
    c.tick(50_000);
    expect(r.check('u', l)).toBeNull();
  });
  it('per hour', () => {
    const c = clock();
    const r = new UserRateLimiter(c.now);
    for (let i = 0; i < 4; i++) {
      expect(r.check('u', l)).toBeNull();
      c.tick(61_000);
    }
    expect(r.check('u', l)).toBeGreaterThan(60);
  });
  it('per day, resets after 24 h', () => {
    const c = clock();
    const r = new UserRateLimiter(c.now);
    const big = { perMin: 99, perHour: 99, perDay: 3 };
    for (let i = 0; i < 3; i++) {
      expect(r.check('u', big)).toBeNull();
      c.tick(3_600_001);
    }
    expect(r.check('u', big)).toBeGreaterThan(3600);
    c.tick(21 * 3600_000);
    expect(r.check('u', big)).toBeNull();
  });
  it('a refused attempt is not counted', () => {
    const c = clock();
    const r = new UserRateLimiter(c.now);
    r.check('u', l);
    r.check('u', l);
    for (let i = 0; i < 10; i++) r.check('u', l);
    c.tick(61_000);
    expect(r.check('u', l)).toBeNull();
  });
});

describe('VoiceIdempotency', () => {
  const H = VoiceIdempotency.hash;
  const a = Buffer.from('audio-a');
  const mk = () => {
    const c = clock();
    const i = new VoiceIdempotency();
    i.now = c.now;
    return { i, c };
  };

  it('hit: same user+key+audio runs the provider once', async () => {
    const { i } = mk();
    const fn = jest.fn(async () => result());
    const r1 = await i.run('u', 'k1', H(a), fn);
    const r2 = await i.run('u', 'k1', H(a), fn);
    expect(fn).toHaveBeenCalledTimes(1);
    expect([r1.replayed, r2.replayed]).toEqual([false, true]);
    expect(r2.result).toBe(r1.result);
  });
  it('in flight: a second request awaits the same promise', async () => {
    const { i } = mk();
    let done!: (r: VoiceResult) => void;
    const fn = jest.fn(() => new Promise<VoiceResult>((r) => (done = r)));
    const p1 = i.run('u', 'k', H(a), fn);
    const p2 = i.run('u', 'k', H(a), fn);
    done(result());
    const [r1, r2] = await Promise.all([p1, p2]);
    expect(fn).toHaveBeenCalledTimes(1);
    expect(r2.replayed).toBe(true);
    expect(r2.result).toBe(r1.result);
  });
  it('same key, different audio: 422 IDEMPOTENCY_KEY_REUSED, no provider call', async () => {
    const { i } = mk();
    const fn = jest.fn(async () => result());
    await i.run('u', 'k', H(a), fn);
    const e: any = await i.run('u', 'k', H(Buffer.from('audio-b')), fn).catch((x) => x);
    expect(e.getStatus()).toBe(422);
    expect(code(e)).toBe('IDEMPOTENCY_KEY_REUSED');
    expect(fn).toHaveBeenCalledTimes(1);
  });
  it('TTL 2 minutes: expired entry runs again (and then the key may carry other audio)', async () => {
    const { i, c } = mk();
    const fn = jest.fn(async () => result());
    await i.run('u', 'k', H(a), fn);
    c.tick(119_000);
    expect((await i.run('u', 'k', H(a), fn)).replayed).toBe(true);
    c.tick(2_000);
    expect((await i.run('u', 'k', H(Buffer.from('other')), fn)).replayed).toBe(false);
    expect(fn).toHaveBeenCalledTimes(2);
  });
  it('keys are per user', async () => {
    const { i } = mk();
    const fn = jest.fn(async () => result());
    await i.run('u1', 'k', H(a), fn);
    expect((await i.run('u2', 'k', H(Buffer.from('x')), fn)).replayed).toBe(false);
  });
  it('failures are not cached: the retry runs; waiting requests share the failure', async () => {
    const { i } = mk();
    let fail!: (e: Error) => void;
    const p1 = i.run('u', 'k', H(a), () => new Promise<VoiceResult>((_r, rej) => (fail = rej)));
    const p2 = i.run('u', 'k', H(a), async () => result());
    fail(new Error('boom'));
    await expect(p1).rejects.toThrow('boom');
    await expect(p2).rejects.toThrow('boom');
    const fn = jest.fn(async () => result());
    await i.run('u', 'k', H(a), fn);
    expect(fn).toHaveBeenCalledTimes(1);
  });
  it('cache size is capped (oldest evicted)', async () => {
    const { i } = mk();
    i.maxEntries = 3;
    const fn = jest.fn(async () => result());
    for (const k of ['1', '2', '3', '4']) await i.run('u', k, H(a), fn);
    expect((i as any).map.size).toBe(3);
    await i.run('u', '1', H(a), fn); // evicted: runs again
    expect(fn).toHaveBeenCalledTimes(5);
  });
});

describe('VoiceMetrics', () => {
  it('counts by outcome and fills latency buckets; the user is hashed', () => {
    const m = new VoiceMetrics();
    const base = { bytes: 1, seconds: 1, model: 'm', retries: 1, drafts: 0, warnings: [], tokens: null, user: VoiceMetrics.userHash('user-1'), rid: 'r' };
    m.record({ ...base, outcome: 'ok', ms: 400 });
    m.record({ ...base, outcome: 'ok', ms: 1500 });
    m.record({ ...base, outcome: 'VOICE_BAD_OUTPUT', ms: 90_000 });
    const s = m.snapshot();
    expect(s.outcomes).toEqual({ ok: 2, VOICE_BAD_OUTPUT: 1 });
    expect(s.retries).toBe(3);
    expect(s.latency.counts).toEqual([1, 0, 1, 0, 0, 0, 0, 1]);
    expect(VoiceMetrics.userHash('user-1')).toMatch(/^[0-9a-f]{12}$/);
    expect(VoiceMetrics.userHash('user-1')).not.toContain('user');
  });
});
