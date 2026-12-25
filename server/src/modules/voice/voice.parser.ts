import {
  GatewayTimeoutException,
  Logger,
  ServiceUnavailableException,
} from '@nestjs/common';
import { coded } from '../../common/coded-exception';
import { VoiceBadOutput } from './voice.guard';
import { busy } from './voice.gate';
import { contextMessage, VOICE_SYSTEM_PROMPT } from './voice.prompt';
import { ParseInput, RawVoiceOutput, VoiceParser } from './voice.types';

const TIMEOUT_MS = 60_000;
const nullableString = { type: 'STRING', nullable: true };
const nullableBool = { type: 'BOOLEAN', nullable: true };
const nullableInt = { type: 'INTEGER', nullable: true };

/** Gemini `responseSchema` (OpenAPI subset). Enums constrain kind/calendar/relative; everything is re-validated server-side anyway. */
export const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    transcript: { type: 'STRING' },
    languages: { type: 'ARRAY', items: { type: 'STRING' } },
    noisy: { type: 'BOOLEAN' },
    transactions: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          kind: { type: 'STRING', enum: ['expense', 'income', 'transfer'] },
          amount: { type: 'NUMBER', nullable: true },
          amountUnclear: nullableBool,
          currencyMentioned: nullableString,
          category: nullableString,
          categoryGuessed: nullableBool,
          suggestedNewCategory: nullableString,
          account: nullableString,
          accountGuessed: nullableBool,
          toAccount: nullableString,
          dateText: nullableString,
          dateCalendar: { type: 'STRING', enum: ['BS', 'AD'], nullable: true },
          day: nullableInt,
          month: nullableString,
          year: nullableInt,
          relativeDate: {
            type: 'STRING',
            enum: [
              'today',
              'yesterday',
              'day_before_yesterday',
              'same_as_previous',
            ],
            nullable: true,
          },
          fundedByPrevious: nullableBool,
          note: nullableString,
          confidence: { type: 'NUMBER', nullable: true },
        },
        required: ['kind', 'amount'],
      },
    },
  },
  required: ['transcript', 'languages', 'noisy', 'transactions'],
};

/** What went wrong at the provider; the service decides retry (server, timeout only) and breaker accounting from it. */
export type ProviderKind = 'server' | 'client' | 'timeout' | 'quota';
export const kindOf = (e: unknown): ProviderKind | undefined => (e as any)?.providerKind;
const tag = <T extends object>(e: T, k: ProviderKind): T => Object.assign(e, { providerKind: k });

export const providerError = (kind: ProviderKind = 'server') =>
  tag(
    coded(
      ServiceUnavailableException,
      'VOICE_PROVIDER_ERROR',
      'Voice service is temporarily unavailable, try again',
    ),
    kind,
  );
export const providerTimeout = () =>
  tag(
    coded(
      GatewayTimeoutException,
      'VOICE_TIMEOUT',
      'Voice service took too long, try again with a shorter recording',
    ),
    'timeout',
  );
/** Provider 429 = our quota is exhausted: VOICE_BUSY (Retry-After from the provider when it sends a sane one). */
export const providerQuota = (retryAfter?: number) =>
  tag(busy(retryAfter && retryAfter >= 1 && retryAfter <= 600 ? retryAfter : 60), 'quota');

/**
 * Gemini REST (generateContent). The key travels only in the x-goog-api-key header; provider bodies are never logged or returned
 * (only the HTTP status is logged). Relies on: candidates[0].content.parts[*].text (JSON), candidates[0].finishReason, promptFeedback.blockReason.
 */
export class GeminiVoiceParser implements VoiceParser {
  readonly enabled = true;
  private readonly log = new Logger('voice');

  constructor(
    private readonly apiKey: string,
    private readonly model: string,
    private readonly fetchImpl: typeof fetch = fetch,
    private readonly timeoutMs = TIMEOUT_MS,
  ) {}

  async parse({ audio, mime, context }: ParseInput): Promise<RawVoiceOutput> {
    const body = {
      systemInstruction: { parts: [{ text: VOICE_SYSTEM_PROMPT }] },
      contents: [
        {
          role: 'user',
          parts: [
            { text: contextMessage(context) },
            { inlineData: { mimeType: mime, data: audio.toString('base64') } },
          ],
        },
      ],
      generationConfig: {
        temperature: 0.1,
        responseMimeType: 'application/json',
        responseSchema: RESPONSE_SCHEMA,
        maxOutputTokens: 8192,
        ...(process.env.VOICE_THINKING ? { thinkingConfig: { thinkingLevel: process.env.VOICE_THINKING } } : {}),
      },
    };
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), this.timeoutMs);
    try {
      const res = await this.fetchImpl(
        `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(this.model)}:generateContent`,
        {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            'x-goog-api-key': this.apiKey,
          },
          body: JSON.stringify(body),
          redirect: 'error',
          signal: ctl.signal,
        },
      );
      if (!res.ok) {
        // provider error text (never the request/audio); capped. Gemini's error.message is a diagnostic string.
        const why = await Promise.resolve().then(() => res.json()).then((j: any) => String(j?.error?.message ?? '').slice(0, 200), () => '');
        this.log.warn(`provider answered HTTP ${res.status} ${why}`);
        if (res.status === 429) throw providerQuota(Number(res.headers?.get?.('retry-after')));
        throw providerError(res.status >= 500 ? 'server' : 'client');
      }
      return this.extract(await res.json());
    } catch (e) {
      if (
        e instanceof ServiceUnavailableException ||
        e instanceof GatewayTimeoutException ||
        e instanceof VoiceBadOutput
      )
        throw e;
      if (ctl.signal.aborted) throw providerTimeout();
      this.log.warn(`provider call failed (${(e as Error)?.name ?? 'error'})`); // name only: messages can embed URLs/bodies
      throw providerError();
    } finally {
      clearTimeout(timer);
    }
  }

  /** Malformed / empty / blocked / truncated output is VoiceBadOutput (the guard's family), never a provider error. */
  private extract(j: any): RawVoiceOutput {
    const cand = j?.candidates?.[0];
    const finish = String(cand?.finishReason ?? '').slice(0, 30);
    const blocked = !!j?.promptFeedback?.blockReason;
    const text = (cand?.content?.parts ?? [])
      .map((p: any) => (typeof p?.text === 'string' ? p.text : ''))
      .join('');
    if (!text) {
      this.log.warn(`provider returned no content (blocked=${blocked ? 'yes' : 'no'}, finish=${finish || '-'})`);
      throw new VoiceBadOutput(blocked ? 'blocked' : 'empty', !blocked);
    }
    let out: RawVoiceOutput;
    try {
      out = JSON.parse(text);
    } catch {
      this.log.warn(`provider returned invalid JSON (finish=${finish || '-'})`);
      throw new VoiceBadOutput(finish === 'MAX_TOKENS' ? 'truncated' : 'malformed');
    }
    if (!out || typeof out !== 'object' || Array.isArray(out))
      throw new VoiceBadOutput('structure');
    if (finish === 'MAX_TOKENS') out.truncated = true;
    const u = j?.usageMetadata;
    const n = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? v : undefined);
    out.meta = {
      finishReason: finish || undefined,
      blocked,
      usage: u ? { prompt: n(u.promptTokenCount), output: n(u.candidatesTokenCount), total: n(u.totalTokenCount) } : undefined,
    };
    return out;
  }
}
