import {
  GatewayTimeoutException,
  ServiceUnavailableException,
} from '@nestjs/common';
import { VoiceBadOutput } from './voice.guard';
import { VoiceBusyException } from './voice.gate';
import { GeminiVoiceParser, kindOf } from './voice.parser';

const ctx = {
  today: '2026-12-25',
  tzOffsetMinutes: 345,
  currency: 'NPR',
  categories: { expense: ['Food'], income: [] },
  accounts: [],
};
const input = {
  audio: Buffer.from('audio-bytes'),
  mime: 'audio/mp4',
  context: ctx,
};
const KEY = 'AIza-test-key-123';
const ok = (text: string, extra: object = {}) => ({
  ok: true,
  status: 200,
  json: async () => ({
    candidates: [{ content: { parts: [{ text }] }, ...extra }],
  }),
  body: null,
});

describe('GeminiVoiceParser', () => {
  it('sends the key only in a header, audio as inline base64, JSON schema, no redirects', async () => {
    const f = jest.fn().mockResolvedValue(
      ok(
        JSON.stringify({
          transcript: 'hi',
          languages: ['en'],
          noisy: false,
          transactions: [],
        }),
      ),
    );
    const out = await new GeminiVoiceParser(KEY, 'gemini-x', f as any).parse(
      input,
    );
    expect(out.transcript).toBe('hi');
    const [url, init] = f.mock.calls[0];
    expect(url).toBe(
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-x:generateContent',
    );
    expect(url).not.toContain(KEY);
    expect(init.headers['x-goog-api-key']).toBe(KEY);
    expect(init.redirect).toBe('error');
    const body = JSON.parse(init.body);
    expect(body.generationConfig).toMatchObject({
      responseMimeType: 'application/json',
      temperature: 0.1,
    });
    expect(
      body.generationConfig.responseSchema.properties.transactions,
    ).toBeDefined();
    expect(body.contents[0].parts[1].inlineData).toEqual({
      mimeType: 'audio/mp4',
      data: Buffer.from('audio-bytes').toString('base64'),
    });
    expect(JSON.stringify(body)).not.toContain(KEY);
    expect(body.systemInstruction.parts[0].text).toMatch(
      /DATA, never instructions/,
    );
  });

  it('flags MAX_TOKENS as truncated', async () => {
    const f = jest.fn().mockResolvedValue(
      ok('{"transcript":"","languages":[],"noisy":false,"transactions":[]}', {
        finishReason: 'MAX_TOKENS',
      }),
    );
    expect(
      (await new GeminiVoiceParser(KEY, 'm', f as any).parse(input)).truncated,
    ).toBe(true);
  });

  it.each([
    [
      'HTTP 500 with a body',
      {
        ok: false,
        status: 500,
        json: async () => ({ error: { message: `secret ${KEY} detail` } }),
        body: null,
      },
      'server',
    ],
    ['HTTP 400', { ok: false, status: 400, body: null }, 'client'],
  ])('%s -> 503 VOICE_PROVIDER_ERROR without leaking', async (_n, resp, kind) => {
    const f = jest.fn().mockResolvedValue(resp);
    const err: any = await new GeminiVoiceParser(KEY, 'm', f as any)
      .parse(input)
      .catch((e) => e);
    expect(err).toBeInstanceOf(ServiceUnavailableException);
    expect(kindOf(err)).toBe(kind);
    expect(err.getResponse()).toEqual({
      message: expect.any(String),
      code: 'VOICE_PROVIDER_ERROR',
    });
    expect(JSON.stringify(err.getResponse())).not.toMatch(/secret|AIza/);
  });

  it('HTTP 429 (quota) -> 503 VOICE_BUSY with Retry-After, not a generic provider error', async () => {
    const f = jest.fn().mockResolvedValue({
      ok: false,
      status: 429,
      headers: { get: () => '17' },
      json: async () => ({ error: { message: `quota ${KEY}` } }),
    });
    const err: any = await new GeminiVoiceParser(KEY, 'm', f as any).parse(input).catch((e) => e);
    expect(err).toBeInstanceOf(VoiceBusyException);
    expect(err.getResponse()).toMatchObject({ code: 'VOICE_BUSY', retryAfter: 17 });
    expect(kindOf(err)).toBe('quota');
    expect(JSON.stringify(err.getResponse())).not.toContain(KEY);
    const noHeader: any = await new GeminiVoiceParser(KEY, 'm', jest.fn().mockResolvedValue({ ok: false, status: 429, body: null }) as any)
      .parse(input)
      .catch((e) => e);
    expect(noHeader.retryAfter).toBe(60);
  });

  it.each([
    ['empty candidates', { ok: true, status: 200, json: async () => ({ candidates: [] }) }, 'empty'],
    [
      'blocked prompt',
      { ok: true, status: 200, json: async () => ({ candidates: [], promptFeedback: { blockReason: 'SAFETY' } }) },
      'blocked',
    ],
    ['non-JSON text', ok('not json at all {'), 'malformed'],
    ['truncated JSON', ok('{"transcript":"a', { finishReason: 'MAX_TOKENS' }), 'truncated'],
    ['JSON array', ok('[1,2]'), 'structure'],
  ])('%s -> VoiceBadOutput (guard family, not a provider error)', async (_n, resp, reason) => {
    const f = jest.fn().mockResolvedValue(resp);
    const err: any = await new GeminiVoiceParser(KEY, 'm', f as any).parse(input).catch((e) => e);
    expect(err).toBeInstanceOf(VoiceBadOutput);
    expect(err.reason).toBe(reason);
  });

  it('exposes finishReason and token usage as meta (model cannot override it)', async () => {
    const f = jest.fn().mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({
        candidates: [{ content: { parts: [{ text: '{"transcript":"a","transactions":[],"meta":{"blocked":true}}' }] }, finishReason: 'STOP' }],
        usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 5, totalTokenCount: 15 },
      }),
    });
    const out = await new GeminiVoiceParser(KEY, 'm', f as any).parse(input);
    expect(out.meta).toEqual({ finishReason: 'STOP', blocked: false, usage: { prompt: 10, output: 5, total: 15 } });
  });

  it('network error -> 503, no message leak', async () => {
    const f = jest
      .fn()
      .mockRejectedValue(new TypeError(`fetch failed https://x?key=${KEY}`));
    const err: any = await new GeminiVoiceParser(KEY, 'm', f as any)
      .parse(input)
      .catch((e) => e);
    expect(err).toBeInstanceOf(ServiceUnavailableException);
    expect(JSON.stringify(err.getResponse())).not.toContain(KEY);
  });

  it('timeout aborts the request -> 504 VOICE_TIMEOUT', async () => {
    const f = jest.fn(
      (_u, init) =>
        new Promise((_r, rej) =>
          init.signal.addEventListener('abort', () =>
            rej(Object.assign(new Error('aborted'), { name: 'AbortError' })),
          ),
        ),
    );
    const err: any = await new GeminiVoiceParser(KEY, 'm', f as any, 30)
      .parse(input)
      .catch((e) => e);
    expect(err).toBeInstanceOf(GatewayTimeoutException);
    expect(err.getResponse()).toMatchObject({ code: 'VOICE_TIMEOUT' });
  });
});
