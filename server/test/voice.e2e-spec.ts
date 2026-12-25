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

    it('model output is untrusted: unknown category/amounts are cleaned', async () => {
      fake.next = async () => ({
        transcript: 't',
        languages: ['en'],
        transactions: [
          { kind: 'expense', amount: -3 },
          {
            kind: 'expense',
            amount: 5,
            category: 'hacked',
            relativeDate: 'today',
            note: '<x>\u0000',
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
