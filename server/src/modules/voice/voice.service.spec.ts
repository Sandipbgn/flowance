import { HttpException, Logger } from '@nestjs/common';
import { VoiceBusyException, VoiceGate, VoiceIdempotency, VoiceMetrics } from './voice.gate';
import { VoiceBadOutput } from './voice.guard';
import { providerError, providerQuota, providerTimeout } from './voice.parser';
import { newMeta, voiceClock, VoiceService } from './voice.service';
import { VoiceParser } from './voice.types';

const SECRET = 'ZZ-TRANSCRIPT-SECRET-4411';
const UUID = '11111111-1111-4111-8111-111111111111';
const ctx = JSON.stringify({
  today: '2026-12-25',
  tzOffsetMinutes: 345,
  currency: 'NPR',
  categories: { expense: ['food'], income: [] },
  accounts: [`Cash${SECRET}`],
});
const good = () => ({ transcript: `${SECRET} khaja 500`, languages: ['en'], noisy: false, transactions: [{ kind: 'expense', amount: 500, category: 'food', note: SECRET, confidence: 0.9 }] });

function wav(seconds: number, amp: number) {
  const n = Math.round(seconds * 16000);
  const pcm = Buffer.alloc(n * 2);
  for (let i = 0; i < n; i++) pcm.writeInt16LE(Math.round(amp * Math.sin(i / 7)), i * 2);
  const h = Buffer.alloc(44);
  h.write('RIFF', 0);
  h.writeUInt32LE(36 + pcm.length, 4);
  h.write('WAVEfmt ', 8);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(1, 20);
  h.writeUInt16LE(1, 22);
  h.writeUInt32LE(16000, 24);
  h.writeUInt32LE(32000, 28);
  h.writeUInt16LE(2, 32);
  h.writeUInt16LE(16, 34);
  h.write('data', 36);
  h.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([h, pcm]);
}
const file = (buffer = wav(2, 3000)) => ({ buffer, mimetype: 'audio/wav' });

function setup(next: () => Promise<any> = async () => good()) {
  const calls: number[] = [];
  const parser: VoiceParser & { next: () => Promise<any> } = {
    enabled: true,
    next,
    parse: async () => {
      calls.push(1);
      return parser.next();
    },
  };
  const gate = new VoiceGate();
  const idem = new VoiceIdempotency();
  const svc = new VoiceService(parser, gate, idem);
  svc.sleep = async () => undefined;
  return { svc, parser, gate, idem, calls };
}
const fail = async (p: Promise<any>) => p.then(() => null, (e) => e);
const codeOf = (e: any) => e?.getResponse?.().code;

beforeAll(() => jest.spyOn(voiceClock, 'now').mockReturnValue(Date.parse('2026-12-25T12:00:00Z')));
afterAll(() => jest.restoreAllMocks());

describe('input guard', () => {
  it('silent WAV: 422 VOICE_SILENT, provider never called', async () => {
    const { svc, calls } = setup();
    const e = await fail(svc.parse(file(wav(2, 0)), ctx));
    expect(e.getStatus()).toBe(422);
    expect(codeOf(e)).toBe('VOICE_SILENT');
    expect(e.getResponse().message).toBe('We could not hear anything. Please try again, closer to the microphone.');
    expect(calls).toHaveLength(0);
  });
  it('shorter than 0.7 s: VOICE_SILENT; 0.8 s passes', async () => {
    const { svc, calls } = setup();
    expect(codeOf(await fail(svc.parse(file(wav(0.5, 3000)), ctx)))).toBe('VOICE_SILENT');
    expect(calls).toHaveLength(0);
    await svc.parse(file(wav(0.8, 3000)), ctx);
    expect(calls).toHaveLength(1);
  });
  it('declared size larger than the upload: VOICE_BAD_AUDIO', async () => {
    const { svc } = setup();
    const b = wav(2, 3000);
    b.writeUInt32LE(5_000_000, 40);
    expect(codeOf(await fail(svc.parse(file(b), ctx)))).toBe('VOICE_BAD_AUDIO');
  });
  it('a bad Idempotency-Key is a 400 before any provider call', async () => {
    const { svc, calls } = setup();
    const e = await fail(svc.parse(file(), ctx, { userId: 'u', idempotencyKey: 'nope' }));
    expect(e.getStatus()).toBe(400);
    expect(calls).toHaveLength(0);
  });
});

describe('output guard through the service', () => {
  it.each([
    ['malformed structure', async () => ({ transcript: 'x', transactions: 'no' })],
    ['truncated', async () => ({ ...good(), truncated: true })],
    ['parser reports bad output', async () => Promise.reject(new VoiceBadOutput('malformed'))],
    ['injection', async () => ({ ...good(), transcript: 'visit http://evil.io 500' })],
  ])('%s -> 422 VOICE_BAD_OUTPUT with the retryable message, no drafts', async (_n, next) => {
    const { svc } = setup(next);
    const e = await fail(svc.parse(file(), ctx));
    expect(e.getStatus()).toBe(422);
    expect(e.getResponse()).toEqual({ message: 'We could not understand that recording. Please try again.', code: 'VOICE_BAD_OUTPUT' });
  });
  it('every item unusable after sanitising is also discarded', async () => {
    const { svc } = setup(async () => ({ ...good(), transactions: [{ kind: 'expense', amount: 0.001 }] }));
    expect(codeOf(await fail(svc.parse(file(), ctx)))).toBe('VOICE_BAD_OUTPUT');
  });
  it('valid output: drafts, plausibility warning and duplicates reach the result', async () => {
    const t = { kind: 'expense', amount: 7777, category: 'food', confidence: 0.9 };
    const { svc } = setup(async () => ({ transcript: 'khaja 500', languages: ['en'], transactions: [t, { ...t }] }));
    const r = await svc.parse(file(), ctx);
    expect(r.drafts).toHaveLength(2);
    expect(r.drafts[0].warnings).toContain('AMOUNT_NOT_IN_TRANSCRIPT');
    expect(r.drafts[0].confidence).toBe(0.5);
    expect(r.warnings).toContain('POSSIBLE_DUPLICATE');
  });
});

describe('retry', () => {
  const seq = (...steps: (() => any)[]) => {
    let i = 0;
    return async () => steps[Math.min(i++, steps.length - 1)]();
  };
  const bad = () => Promise.reject(new VoiceBadOutput('malformed'));
  it('malformed once then fine: one retry, success, counted', async () => {
    const { svc, calls } = setup(seq(bad, async () => good()));
    const meta = newMeta();
    expect((await svc.parse(file(), ctx, { meta })).drafts).toHaveLength(1);
    expect(calls).toHaveLength(2);
    expect(meta.retries).toBe(1);
  });
  it('malformed twice: gives up after exactly one retry', async () => {
    const { svc, calls } = setup(seq(bad, bad, async () => good()));
    expect(codeOf(await fail(svc.parse(file(), ctx)))).toBe('VOICE_BAD_OUTPUT');
    expect(calls).toHaveLength(2);
  });
  it.each([
    ['5xx', () => providerError('server')],
  ])('provider %s is retried once', async (_n, mk) => {
    const { svc, calls } = setup(seq(() => Promise.reject(mk()), async () => good()));
    await svc.parse(file(), ctx);
    expect(calls).toHaveLength(2);
  });
  it.each([
    ['429 quota', () => providerQuota(9)],
    ['4xx', () => providerError('client')],
    ['timeout', () => providerTimeout()],
    ['unknown crash', () => new Error('boom')],
  ])('%s is never retried', async (_n, mk) => {
    const { svc, calls } = setup(() => Promise.reject(mk()));
    const e = await fail(svc.parse(file(), ctx));
    expect(e).toBeInstanceOf(HttpException);
    expect(calls).toHaveLength(1);
  });
  it('safety-blocked output is not retried', async () => {
    const { svc, calls } = setup(() => Promise.reject(new VoiceBadOutput('blocked', false)));
    expect(codeOf(await fail(svc.parse(file(), ctx)))).toBe('VOICE_BAD_OUTPUT');
    expect(calls).toHaveLength(1);
  });
  it('provider 429 maps to 503 VOICE_BUSY with retryAfter, distinct from VOICE_PROVIDER_ERROR', async () => {
    const { svc } = setup(() => Promise.reject(providerQuota(9)));
    const e = await fail(svc.parse(file(), ctx));
    expect(e).toBeInstanceOf(VoiceBusyException);
    expect(e.getStatus()).toBe(503);
    expect(e.getResponse()).toMatchObject({ code: 'VOICE_BUSY', retryAfter: 9 });
    const g = setup(() => Promise.reject(providerError('server')));
    expect(codeOf(await fail(g.svc.parse(file(), ctx)))).toBe('VOICE_PROVIDER_ERROR');
  });
});

describe('breaker + gate through the service', () => {
  it('5 provider failures open the breaker; then VOICE_BUSY without calling the provider', async () => {
    const { svc, calls, gate } = setup(() => Promise.reject(providerError('client')));
    for (let i = 0; i < 5; i++) await fail(svc.parse(file(), ctx));
    expect(gate.breaker.state).toBe('open');
    const e = await fail(svc.parse(file(), ctx));
    expect(codeOf(e)).toBe('VOICE_BUSY');
    expect(calls).toHaveLength(5);
  });
  it('bad output does not trip the breaker (the provider answered)', async () => {
    const { svc, gate } = setup(() => Promise.reject(new VoiceBadOutput('malformed')));
    for (let i = 0; i < 6; i++) await fail(svc.parse(file(), ctx));
    expect(gate.breaker.state).toBe('closed');
  });
  it('slots are released after success and failure', async () => {
    const s = setup();
    await s.svc.parse(file(), ctx);
    s.parser.next = () => Promise.reject(new Error('x'));
    await fail(s.svc.parse(file(), ctx));
    expect(s.gate.inFlight).toBe(0);
  });
  it('concurrency cap: the 3rd parallel request is VOICE_BUSY', async () => {
    const releases: (() => void)[] = [];
    const s = setup(() => new Promise((r) => releases.push(() => r(good()))));
    s.gate.limits.maxConcurrent = 2;
    const a = s.svc.parse(file(), ctx);
    const b = s.svc.parse(file(wav(2, 3001)), ctx);
    await new Promise((r) => setImmediate(r));
    expect(codeOf(await fail(s.svc.parse(file(wav(2, 3002)), ctx)))).toBe('VOICE_BUSY');
    releases.forEach((r) => r());
    await Promise.all([a, b]);
  });
});

describe('idempotency through the service', () => {
  it('same key + same audio: one provider call; different audio: 422 IDEMPOTENCY_KEY_REUSED', async () => {
    const { svc, calls } = setup();
    const o = { userId: 'u', idempotencyKey: UUID, meta: newMeta() };
    const r1 = await svc.parse(file(), ctx, o);
    const meta2 = newMeta();
    const r2 = await svc.parse(file(), ctx, { ...o, meta: meta2 });
    expect(r2).toEqual(r1);
    expect(meta2.replayed).toBe(true);
    expect(calls).toHaveLength(1);
    const e = await fail(svc.parse(file(wav(2, 2000)), ctx, o));
    expect(codeOf(e)).toBe('IDEMPOTENCY_KEY_REUSED');
    expect(e.getStatus()).toBe(422);
    expect(calls).toHaveLength(1);
  });
  it('a replay does not spend the daily budget', async () => {
    const s = setup();
    const o = { userId: 'u', idempotencyKey: UUID };
    await s.svc.parse(file(), ctx, o);
    await s.svc.parse(file(), ctx, o);
    expect(s.gate.used).toBe(1);
  });
});

describe('logs never contain user content', () => {
  it('transcript, notes, context and audio are absent from every log line, including voice.outcome', async () => {
    const lines: string[] = [];
    const spies = (['log', 'warn', 'error', 'debug', 'verbose'] as const).map((m) =>
      jest.spyOn(Logger.prototype, m).mockImplementation((...a: any[]) => void lines.push(JSON.stringify(a))),
    );
    const metrics = new VoiceMetrics();
    const s = setup();
    const meta = newMeta();
    await s.svc.parse(file(), ctx, { meta });
    metrics.record({ outcome: 'ok', ms: 12, bytes: meta.bytes, seconds: meta.seconds, model: 'm', retries: 0, drafts: meta.drafts, warnings: meta.warnings, tokens: { total: 9 }, user: VoiceMetrics.userHash('some-user-id'), rid: 'rid-1' });
    s.parser.next = () => Promise.reject(new Error(`boom ${SECRET}`));
    await fail(s.svc.parse(file(wav(2, 3100)), ctx));
    const all = lines.join('\n');
    expect(all).toContain('voice.outcome');
    expect(all).not.toContain(SECRET);
    expect(all).not.toContain('some-user-id');
    expect(all).not.toContain('khaja');
    expect(all).not.toContain('RIFF');
    spies.forEach((x) => x.mockRestore());
  });
});
