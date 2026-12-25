import {
  INestApplication,
  Logger,
  ServiceUnavailableException,
} from '@nestjs/common';
import { Test } from '@nestjs/testing';
import * as request from 'supertest';
import { VOICE_PARSER, VoiceParser } from '../src/modules/voice/voice.types';
import { bearer, register } from './helpers';

process.env.VOICE_MAX_BYTES = '65536'; // read once by the config module: set before AppModule is first required

const SECRET = 'ZZ-SECRET-MARKER-9137';
const ctx = (o: object = {}) =>
  JSON.stringify({
    today: '2026-12-25',
    tzOffsetMinutes: 345,
    currency: 'NPR',
    uiLanguage: 'en',
    categories: { expense: ['food', 'lend', 'Rent'], income: ['Salary'] },
    accounts: ['Cash', 'eSewa'],
    ...o,
  });
const pad = (head: number[], n = 400) =>
  Buffer.concat([Buffer.from(head), Buffer.alloc(n, 3)]);
const m4a = () => pad([0, 0, 0, 0x18, ...Buffer.from('ftypM4A ')]);
/** 16 kHz mono 16-bit PCM WAV with a tone of the given amplitude (0 = silence). */
const wav = (seconds: number, amp: number) => {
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
};
const png = () => pad([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const memo = {
  transcript: `${SECRET} १५ गते ५०० lend`,
  languages: ['ne', 'en'],
  noisy: false,
  transactions: [
    {
      kind: 'expense',
      amount: 500,
      category: 'lend',
      dateCalendar: 'BS',
      dateText: '१५ गते',
      day: 15,
      note: SECRET,
      confidence: 0.8,
    },
    {
      kind: 'expense',
      amount: 50,
      category: 'food',
      relativeDate: 'same_as_previous',
      confidence: 0.7,
    },
  ],
};

jest.setTimeout(30_000);

// The fixtures' "today" is 2026-12-25; the bound check on `today` runs against this fixed clock.
beforeAll(() => {
  // required here, not imported: the config module reads VOICE_MAX_BYTES once, when it is first loaded
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const { voiceClock } = require('../src/modules/voice/voice.service');
  jest
    .spyOn(voiceClock, 'now')
    .mockReturnValue(Date.parse('2026-12-25T12:00:00+05:45'));
});

describe('Voice (e2e)', () => {
  let app: INestApplication;
  let a: { token: string }, b: { token: string };
  let fake: VoiceParser & { calls: any[]; next: () => Promise<any> };
  const http = () => request(app.getHttpServer());
  const parse = (
    token: string | null,
    file: { buf: Buffer; type?: string } | null,
    context: string | null = ctx(),
  ) => {
    let r = http().post('/voice/parse');
    if (token) r = r.set(bearer(token));
    if (file)
      r = r.attach('audio', file.buf, {
        filename: 'memo.m4a',
        contentType: file.type ?? 'audio/mp4',
      });
    if (context !== null) r = r.field('context', context);
    return r;
  };

  async function boot(overrides: Record<string, string> = {}, enabled = true) {
    Object.assign(process.env, overrides);
    const { AppModule } = require('../src/app.module');
    const { configureApp } = require('../src/app.setup');
    fake = {
      enabled,
      calls: [],
      next: async () => memo,
      parse: async (i) => {
        fake.calls.push(i);
        return fake.next();
      },
    };
    const mod = await Test.createTestingModule({ imports: [AppModule] })
      .overrideProvider(VOICE_PARSER)
      .useValue(fake)
      .compile();
    const nest = mod.createNestApplication();
    configureApp(nest);
    await nest.init();
    return nest;
  }
  afterEach(() => {
    delete process.env.VOICE_RATE_PER_MIN;
    delete process.env.VOICE_RATE_PER_HOUR;
    delete process.env.VOICE_RATE_PER_DAY;
  });

  describe('enabled', () => {
    beforeAll(async () => {
      app = await boot();
      a = await register(app, 'va');
      b = await register(app, 'vb');
    });
    afterAll(async () => {
      await app.close();
    });
    beforeEach(() => {
      fake.calls.length = 0;
      fake.next = async () => memo;
    });

    it('status: enabled + limits; 401 without a token', async () => {
      await http().get('/voice/status').expect(401);
      expect(
        (await http().get('/voice/status').set(bearer(a.token)).expect(200))
          .body,
      ).toEqual({ enabled: true, maxSeconds: 180, maxBytes: 65536 });
    });

    it('parse: 401 without a token, no provider call', async () => {
      await parse(null, { buf: m4a() }).expect(401);
      expect(fake.calls).toHaveLength(0);
    });

    it('success: contract shape, dates resolved by our code, audio type from the bytes', async () => {
      const res = await parse(a.token, { buf: m4a() }).expect(200);
      expect(res.body).toMatchObject({
        transcript: memo.transcript,
        languages: ['ne', 'en'],
        warnings: [],
      });
      expect(res.body.drafts).toEqual([
        {
          ref: 'd1',
          kind: 'expense',
          amount: 500,
          currencyMentioned: null,
          category: 'lend',
          suggestedNewCategory: null,
          account: null,
          toAccount: null,
          date: '2026-12-01',
          dateText: '१५ गते',
          dateCalendar: 'BS',
          dateBs: '2083-08-15',
          note: SECRET,
          confidence: 0.8,
          warnings: ['DATE_GUESSED'],
        },
        expect.objectContaining({
          ref: 'd2',
          amount: 50,
          category: 'food',
          date: '2026-12-01',
          dateBs: '2083-08-15',
        }),
      ]);
      expect(fake.calls).toHaveLength(1);
      expect(fake.calls[0].mime).toBe('audio/mp4');
      expect(fake.calls[0].context.today).toBe('2026-12-25');
      expect(Buffer.isBuffer(fake.calls[0].audio)).toBe(true);
    });

    it('a note recorded 10 days ago is parsed relative to that day', async () => {
      fake.next = async () => ({
        transcript: 't',
        languages: ['en'],
        transactions: [
          { kind: 'expense', amount: 5, category: 'food', relativeDate: 'yesterday' },
        ],
      });
      const res = await parse(a.token, { buf: m4a() }, ctx({ today: '2026-12-15' })).expect(200);
      expect(res.body.drafts[0].date).toBe('2026-12-14');
      expect(fake.calls[fake.calls.length - 1].context.today).toBe('2026-12-15');
    });

    it('model output is untrusted: unknown category and control characters are cleaned', async () => {
      fake.next = async () => ({
        transcript: 'tea 5',
        languages: ['en'],
        transactions: [
          {
            kind: 'expense',
            amount: 5,
            category: 'hacked',
            relativeDate: 'today',
            note: 'a\u0000b',
          },
        ],
      });
      const res = await parse(a.token, { buf: m4a() }).expect(200);
      expect(res.body.drafts).toHaveLength(1);
      expect(res.body.drafts[0]).toMatchObject({
        category: null,
        suggestedNewCategory: 'hacked',
        date: '2026-12-25',
      });
    });

    it.each([
      ['negative amount', { kind: 'expense', amount: -3 }, 2],
      ['unknown kind', { kind: 'gift', amount: 5 }, 2],
      ['markup in a note (injection signature: not retried)', { kind: 'expense', amount: 5, note: '<x>' }, 1],
    ])('output guard: %s discards the whole result -> 422 VOICE_BAD_OUTPUT', async (_n, t, calls) => {
      fake.next = async () => ({ transcript: 'tea 5 and more', languages: ['en'], transactions: [memo.transactions[0], t] });
      const res = await parse(a.token, { buf: m4a() }).expect(422);
      expect(res.body).toMatchObject({ statusCode: 422, code: 'VOICE_BAD_OUTPUT', message: 'We could not understand that recording. Please try again.' });
      expect(res.body.drafts).toBeUndefined();
      expect(fake.calls).toHaveLength(calls);
    });

    it('a bad output on the first try, good on the retry -> 200', async () => {
      let n = 0;
      fake.next = async () => (n++ ? memo : { transcript: 'x', transactions: 'nope' });
      const res = await parse(a.token, { buf: m4a() }).expect(200);
      expect(res.body.drafts).toHaveLength(2);
      expect(fake.calls).toHaveLength(2);
    });

    it('silent WAV -> 422 VOICE_SILENT, too short too; the provider is never called', async () => {
      const silentWav = await parse(a.token, { buf: wav(1, 0), type: 'audio/wav' }).expect(422);
      expect(silentWav.body).toMatchObject({ code: 'VOICE_SILENT', message: 'We could not hear anything. Please try again, closer to the microphone.' });
      expect((await parse(a.token, { buf: wav(0.3, 3000), type: 'audio/wav' }).expect(422)).body.code).toBe('VOICE_SILENT');
      await parse(a.token, { buf: wav(1, 3000), type: 'audio/wav' }).expect(200);
      expect(fake.calls).toHaveLength(1);
    });

    it('a WAV whose header claims more data than was uploaded -> 400 VOICE_BAD_AUDIO', async () => {
      const b = wav(1, 3000);
      b.writeUInt32LE(900_000, 40);
      expect((await parse(a.token, { buf: b, type: 'audio/wav' }).expect(400)).body.code).toBe('VOICE_BAD_AUDIO');
    });

    describe('Idempotency-Key (in memory)', () => {
      const KEY = '22222222-2222-4222-8222-222222222222';
      const withKey = (token: string, buf: Buffer, key: string) => parse(token, { buf }).set('Idempotency-Key', key);
      it('same key + same audio: one provider call, same answer; different audio: 422 IDEMPOTENCY_KEY_REUSED', async () => {
        const k = KEY.replace(/2/g, '3');
        const r1 = await withKey(a.token, m4a(), k).expect(200);
        const r2 = await withKey(a.token, m4a(), k).expect(200);
        expect(r2.body).toEqual(r1.body);
        expect(fake.calls).toHaveLength(1);
        const r3 = await withKey(a.token, pad([0, 0, 0, 0x18, ...Buffer.from('ftypM4A ')], 900), k).expect(422);
        expect(r3.body.code).toBe('IDEMPOTENCY_KEY_REUSED');
        expect(fake.calls).toHaveLength(1);
        await withKey(b.token, m4a(), k).expect(200); // keys are per user
        expect(fake.calls).toHaveLength(2);
      });
      it('same key while the first call is still running awaits it', async () => {
        const k = KEY.replace(/2/g, '4');
        let done!: () => void;
        fake.next = () => new Promise((r) => (done = () => r(memo)));
        const p1 = withKey(a.token, m4a(), k).then((r) => r);
        const p2 = withKey(a.token, m4a(), k).then((r) => r);
        await new Promise((r) => setTimeout(r, 300));
        done();
        const [r1, r2] = await Promise.all([p1, p2]);
        expect([r1.status, r2.status]).toEqual([200, 200]);
        expect(fake.calls).toHaveLength(1);
      });
      it('a malformed key is a 400', async () => {
        await withKey(a.token, m4a(), 'not-a-uuid').expect(400);
        expect(fake.calls).toHaveLength(0);
      });
    });

    describe('cost control', () => {
      const { VoiceGate } = require('../src/modules/voice/voice.gate');
      const { providerQuota } = require('../src/modules/voice/voice.parser');
      let gate: any;
      beforeEach(() => {
        gate = app.get(VoiceGate);
        gate.breaker.success();
        gate.used = 0;
        gate.limits.dailyBudget = 2000;
        gate.limits.maxConcurrent = 4;
      });
      afterAll(() => gate.breaker.success());

      it('provider 429 (quota) -> 503 VOICE_BUSY + Retry-After, not VOICE_PROVIDER_ERROR', async () => {
        fake.next = async () => {
          throw providerQuota(12);
        };
        const res = await parse(a.token, { buf: m4a() }).expect(503);
        expect(res.body.code).toBe('VOICE_BUSY');
        expect(res.headers['retry-after']).toBe('12');
        expect(fake.calls).toHaveLength(1); // not retried
      });
      it('circuit breaker: after 5 provider failures the next request is 503 VOICE_BUSY without a provider call', async () => {
        fake.next = async () => {
          throw new Error('down');
        };
        for (let i = 0; i < 5; i++) await parse(a.token, { buf: m4a() }).expect(503);
        fake.calls.length = 0;
        const res = await parse(a.token, { buf: m4a() }).expect(503);
        expect(res.body.code).toBe('VOICE_BUSY');
        expect(Number(res.headers['retry-after'])).toBeGreaterThan(0);
        expect(fake.calls).toHaveLength(0);
      });
      it('daily budget spent -> 503 VOICE_BUSY until the next UTC day', async () => {
        gate.limits.dailyBudget = 1;
        await parse(a.token, { buf: m4a() }).expect(200);
        const res = await parse(a.token, { buf: m4a() }).expect(503);
        expect(res.body.code).toBe('VOICE_BUSY');
        expect(Number(res.headers['retry-after'])).toBeGreaterThan(0);
        expect(fake.calls).toHaveLength(1);
      });
      it('concurrency cap -> 503 VOICE_BUSY', async () => {
        gate.limits.maxConcurrent = 1;
        let done!: () => void;
        fake.next = () => new Promise((r) => (done = () => r(memo)));
        const first = parse(a.token, { buf: m4a() }).then((r) => r);
        await new Promise((r) => setTimeout(r, 300));
        expect((await parse(b.token, { buf: m4a() }).expect(503)).body.code).toBe('VOICE_BUSY');
        done();
        expect((await first).status).toBe(200);
      });
    });

    it('logs one voice.outcome line per request, with numbers and codes only', async () => {
      const lines: string[] = [];
      const spies = (['log', 'warn'] as const).map((m) =>
        jest.spyOn(Logger.prototype, m).mockImplementation((...x: any[]) => void lines.push(String(x[0]))),
      );
      await parse(a.token, { buf: m4a() }).expect(200);
      await parse(a.token, { buf: png() }).expect(400);
      spies.forEach((s) => s.mockRestore());
      const out = lines.filter((l) => l.startsWith('voice.outcome'));
      expect(out).toHaveLength(2);
      const ok = JSON.parse(out[0].slice('voice.outcome '.length));
      expect(ok).toMatchObject({ outcome: 'ok', retries: 0, drafts: 2, bytes: expect.any(Number), ms: expect.any(Number) });
      expect(ok.user).toMatch(/^[0-9a-f]{12}$/);
      expect(JSON.parse(out[1].slice('voice.outcome '.length)).outcome).toBe('VOICE_BAD_AUDIO');
      expect(out.join()).not.toContain(SECRET);
    });

    it.each([
      [
        'wrong content-type',
        () => parse(a.token, { buf: m4a(), type: 'image/png' }),
        400,
        'VOICE_BAD_AUDIO',
      ],
      [
        'text/plain',
        () => parse(a.token, { buf: m4a(), type: 'text/plain' }),
        400,
        'VOICE_BAD_AUDIO',
      ],
      [
        'wrong magic bytes (png as audio/mp4)',
        () => parse(a.token, { buf: png() }),
        400,
        'VOICE_BAD_AUDIO',
      ],
      [
        'content-type vs bytes mismatch (m4a as audio/wav)',
        () => parse(a.token, { buf: m4a(), type: 'audio/wav' }),
        400,
        'VOICE_BAD_AUDIO',
      ],
      ['no audio part', () => parse(a.token, null), 400, 'VOICE_BAD_AUDIO'],
      [
        'not multipart',
        () =>
          http()
            .post('/voice/parse')
            .set(bearer(a.token))
            .send({ context: ctx() }),
        400,
        'VOICE_BAD_AUDIO',
      ],
      [
        'too large',
        () =>
          parse(a.token, {
            buf: pad([0, 0, 0, 0x18, ...Buffer.from('ftypM4A ')], 70_000),
          }),
        413,
        'VOICE_TOO_LARGE',
      ],
      [
        'missing context',
        () => parse(a.token, { buf: m4a() }, null),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context not JSON',
        () => parse(a.token, { buf: m4a() }, '{nope'),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context unknown field',
        () => parse(a.token, { buf: m4a() }, ctx({ evil: 1 })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context bad date',
        () => parse(a.token, { buf: m4a() }, ctx({ today: '2026-02-30' })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context today in the future',
        () => parse(a.token, { buf: m4a() }, ctx({ today: '2026-12-28' })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context today more than 30 days back',
        () => parse(a.token, { buf: m4a() }, ctx({ today: '2026-11-20' })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context bad tz',
        () => parse(a.token, { buf: m4a() }, ctx({ tzOffsetMinutes: 900 })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context bad currency',
        () => parse(a.token, { buf: m4a() }, ctx({ currency: 'XXX' })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context 201 accounts',
        () =>
          parse(
            a.token,
            { buf: m4a() },
            ctx({ accounts: Array.from({ length: 201 }, (_, i) => `a${i}`) }),
          ),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context 61-char name',
        () =>
          parse(a.token, { buf: m4a() }, ctx({ accounts: ['x'.repeat(61)] })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
      [
        'context control chars',
        () => parse(a.token, { buf: m4a() }, ctx({ accounts: ['a\u0007b'] })),
        400,
        'VOICE_BAD_CONTEXT',
      ],
    ])('rejects %s', async (_n, call, status, code) => {
      const res = await call().expect(status);
      expect(res.body).toMatchObject({ statusCode: status, code });
      expect(fake.calls).toHaveLength(0);
    });

    it('rejects extra multipart parts', async () => {
      const res = await parse(a.token, { buf: m4a() })
        .field('extra', 'x')
        .expect(400);
      expect(res.body.code).toBe('VOICE_BAD_AUDIO');
    });

    it('rejects a recording whose header says it is too long', async () => {
      const rate = 100,
        secs = 200; // tiny byte rate: 200 s of "audio" fits under the byte cap
      const h = Buffer.alloc(44);
      h.write('RIFF', 0);
      h.write('WAVE', 8);
      h.write('fmt ', 12);
      h.writeUInt32LE(16, 16);
      h.writeUInt32LE(rate, 24);
      h.writeUInt32LE(rate, 28);
      h.write('data', 36);
      h.writeUInt32LE(rate * secs, 40);
      const res = await parse(a.token, {
        buf: Buffer.concat([h, Buffer.alloc(rate * secs)]),
        type: 'audio/wav',
      }).expect(413);
      expect(res.body.code).toBe('VOICE_TOO_LARGE');
      expect(fake.calls).toHaveLength(0);
    });

    it('provider failure -> 503 VOICE_PROVIDER_ERROR, nothing leaked', async () => {
      fake.next = async () => {
        throw Object.assign(
          new ServiceUnavailableException({
            message: 'Voice service is temporarily unavailable, try again',
            code: 'VOICE_PROVIDER_ERROR',
          }),
        );
      };
      const res = await parse(a.token, { buf: m4a() }).expect(503);
      expect(res.body).toMatchObject({
        statusCode: 503,
        code: 'VOICE_PROVIDER_ERROR',
      });
      expect(JSON.stringify(res.body)).not.toContain(SECRET);
    });

    it('an unexpected provider crash is a 503 without its message', async () => {
      fake.next = async () => {
        throw new Error(`boom ${SECRET}`);
      };
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation();
      const res = await parse(a.token, { buf: m4a() }).expect(503);
      expect(res.body.code).toBe('VOICE_PROVIDER_ERROR');
      expect(JSON.stringify(res.body)).not.toContain(SECRET);
      warn.mockRestore();
    });

    it('logs never contain audio, transcript, context or drafts', async () => {
      const spies = (['log', 'warn', 'error', 'debug', 'verbose'] as const).map(
        (m) => jest.spyOn(Logger.prototype, m).mockImplementation(),
      );
      const out = jest.spyOn(process.stdout, 'write');
      await parse(
        a.token,
        { buf: m4a() },
        ctx({ accounts: [`Cash${SECRET}`] }),
      ).expect(200);
      await parse(
        a.token,
        { buf: png() },
        ctx({ accounts: [`Cash${SECRET}`] }),
      ).expect(400);
      fake.next = async () => {
        throw new Error(`boom ${SECRET}`);
      };
      await parse(
        a.token,
        { buf: m4a() },
        ctx({ accounts: [`Cash${SECRET}`] }),
      ).expect(503);
      const logged = [...spies.flatMap((s) => s.mock.calls), ...out.mock.calls]
        .map((c) => JSON.stringify(c))
        .join('\n');
      expect(logged).not.toContain(SECRET);
      expect(logged).not.toContain('ftyp');
      spies.forEach((s) => s.mockRestore());
      out.mockRestore();
    });
  });

  describe('throttle', () => {
    beforeAll(async () => {
      app = await boot();
    });
    afterAll(async () => {
      await app.close();
    });
    it('per user: the 3rd request in a minute is 429 with Retry-After; another user is independent', async () => {
      process.env.VOICE_RATE_PER_MIN = '2';
      a = await register(app, 'vta');
      b = await register(app, 'vtb');
      fake.calls.length = 0;
      await parse(a.token, { buf: m4a() }).expect(200);
      await parse(a.token, { buf: png() }).expect(400); // invalid attempts count too
      const res = await parse(a.token, { buf: m4a() }).expect(429);
      expect(Number(res.headers['retry-after'])).toBeGreaterThan(0);
      expect(fake.calls).toHaveLength(1);
      await parse(b.token, { buf: m4a() }).expect(200);
    });
    it('daily cap', async () => {
      process.env.VOICE_RATE_PER_DAY = '1';
      a = await register(app, 'vda');
      fake.calls.length = 0;
      await parse(a.token, { buf: m4a() }).expect(200);
      const res = await parse(a.token, { buf: m4a() }).expect(429);
      expect(Number(res.headers['retry-after'])).toBeGreaterThan(0);
    });
    it('hourly cap', async () => {
      process.env.VOICE_RATE_PER_HOUR = '1';
      a = await register(app, 'vha');
      fake.calls.length = 0;
      await parse(a.token, { buf: m4a() }).expect(200);
      await parse(a.token, { buf: m4a() }).expect(429);
    });
  });

  describe('disabled (no GEMINI_API_KEY)', () => {
    beforeAll(async () => {
      app = await boot({}, false);
    });
    afterAll(async () => {
      await app.close();
    });
    it('status enabled=false; parse 503 VOICE_DISABLED without touching the provider', async () => {
      a = await register(app, 'vd');
      expect(
        (await http().get('/voice/status').set(bearer(a.token)).expect(200))
          .body.enabled,
      ).toBe(false);
      const res = await parse(a.token, { buf: m4a() }).expect(503);
      expect(res.body).toMatchObject({
        statusCode: 503,
        code: 'VOICE_DISABLED',
      });
      expect(fake.calls).toHaveLength(0);
    });
  });
});
