import {
  BadRequestException,
  HttpException,
  Inject,
  Injectable,
  Logger,
  ServiceUnavailableException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { coded } from '../../common/coded-exception';
import { environment } from '../../config/environment.config';
import {
  ALLOWED_MIMES,
  claimMatches,
  containerConsistent,
  durationSeconds,
  MIN_SECONDS,
  normalizeMime,
  pcmLevel,
  PROVIDER_MIME,
  SILENT_PEAK,
  SILENT_RMS,
  sniff,
} from './voice.audio';
import { VoiceContextDto } from './voice.dto';
import { busy, VoiceGate, VoiceIdempotency } from './voice.gate';
import { badOutputError, guardOutput, VoiceBadOutput } from './voice.guard';
import { kindOf, providerError } from './voice.parser';
import { sanitise } from './voice.resolve';
import { tooLarge } from './voice.upload';
import {
  VOICE_PARSER,
  VoiceContext,
  VoiceParser,
  VoiceResult,
} from './voice.types';

/** Replaceable in tests (e2e pins it to one day). */
export const voiceClock = { now: () => Date.now() };

export const MAX_PAST_DAYS = 30;
const DAY_MS = 86_400_000;

/**
 * A queued voice note is uploaded days after it was recorded, so `today` is the day of the recording: up to
 * [MAX_PAST_DAYS] days back, never in the future (one day of slack for a phone clock that runs fast).
 * Both sides are 'YYYY-MM-DD', which sorts as text.
 */
export function todayInRange(
  today: string,
  tzOffsetMinutes: number,
  nowMs: number,
): boolean {
  const day = (ms: number) =>
    new Date(ms + tzOffsetMinutes * 60_000).toISOString().slice(0, 10);
  return (
    today >= day(nowMs - MAX_PAST_DAYS * DAY_MS) && today <= day(nowMs + DAY_MS)
  );
}

const badAudio = (m: string) =>
  coded(BadRequestException, 'VOICE_BAD_AUDIO', m);
const silent = () =>
  coded(
    UnprocessableEntityException,
    'VOICE_SILENT',
    'We could not hear anything. Please try again, closer to the microphone.',
  );
const KEY_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i; // same contract as common/idempotency

/** Facts about one request for the `voice.outcome` log line. Numbers and fixed codes only, never user content. */
export interface VoiceMeta {
  bytes: number;
  seconds: number | null;
  retries: number;
  drafts: number;
  warnings: string[];
  tokens: { prompt?: number; output?: number; total?: number } | null;
  replayed: boolean;
}
export const newMeta = (): VoiceMeta => ({ bytes: 0, seconds: null, retries: 0, drafts: 0, warnings: [], tokens: null, replayed: false });

const RETRY_DELAY_MS = 250;

@Injectable()
export class VoiceService {
  private readonly log = new Logger('voice');

  /** Tests replace this to skip the real wait before the one retry. */
  sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

  constructor(
    @Inject(VOICE_PARSER) private readonly parser: VoiceParser,
    private readonly gate: VoiceGate,
    private readonly idem: VoiceIdempotency,
  ) {}

  status() {
    return {
      enabled: this.parser.enabled,
      maxSeconds: environment.voice.maxSeconds,
      maxBytes: environment.voice.maxBytes,
    };
  }

  /** Never log or persist anything passed in here: audio, context, transcript and drafts are the user's private data. */
  async parse(
    file: { buffer: Buffer; mimetype: string } | undefined,
    rawContext: unknown,
    opts: { userId?: string; idempotencyKey?: unknown; meta?: VoiceMeta } = {},
  ): Promise<VoiceResult> {
    const meta = opts.meta ?? newMeta();
    if (!this.parser.enabled)
      throw coded(
        ServiceUnavailableException,
        'VOICE_DISABLED',
        'Voice transactions are not enabled on this server',
      );
    if (!file?.buffer?.length) throw badAudio('Missing "audio" file');
    meta.bytes = file.buffer.length;
    const claimed = normalizeMime(file.mimetype);
    if (!ALLOWED_MIMES.includes(claimed))
      throw badAudio('Unsupported audio type');
    const kind = sniff(file.buffer);
    if (!kind || !claimMatches(claimed, kind) || !containerConsistent(file.buffer, kind))
      throw badAudio('The file is not valid audio of the declared type');
    const secs = durationSeconds(file.buffer, kind);
    meta.seconds = secs === null ? null : Math.round(secs * 10) / 10;
    if (secs !== null && secs > environment.voice.maxSeconds + 2)
      throw tooLarge(
        `Recording is longer than ${environment.voice.maxSeconds} seconds`,
      );
    if (secs !== null && secs < MIN_SECONDS) throw silent(); // too short to hold a word: same advice as silence
    if (kind === 'wav') {
      const lvl = pcmLevel(file.buffer);
      if (lvl && (lvl.peak < SILENT_PEAK || lvl.rms < SILENT_RMS)) throw silent();
    }
    const key = opts.idempotencyKey;
    if (key !== undefined && (typeof key !== 'string' || !KEY_RE.test(key)))
      throw new BadRequestException('Idempotency-Key must be a UUID');
    const context = await this.context(rawContext);
    const run = () => this.callProvider(file.buffer, PROVIDER_MIME[kind], context, meta);
    let result: VoiceResult;
    if (typeof key === 'string' && opts.userId) {
      const r = await this.idem.run(opts.userId, key, VoiceIdempotency.hash(file.buffer), run);
      result = r.result;
      meta.replayed = r.replayed;
    } else result = await run();
    meta.drafts = result.drafts.length;
    meta.warnings = [...new Set([...result.warnings, ...result.drafts.flatMap((d) => d.warnings)])];
    return result;
  }

  /** Admission (budget, concurrency, breaker), the provider call with one bounded retry, the output guard, sanitise. */
  private async callProvider(
    audio: Buffer,
    mime: string,
    context: VoiceContext,
    meta: VoiceMeta,
  ): Promise<VoiceResult> {
    const release = this.gate.admit();
    try {
      for (let attempt = 0; ; attempt++) {
        try {
          return await this.once(audio, mime, context, meta);
        } catch (e) {
          const kind = kindOf(e);
          const retry =
            attempt === 0 &&
            (kind === 'server' || (e instanceof VoiceBadOutput && e.retryable));
          if (!retry) throw e instanceof VoiceBadOutput ? badOutputError() : e;
          meta.retries++;
          if (kind) await this.sleep(RETRY_DELAY_MS);
        }
      }
    } finally {
      release();
    }
  }

  private async once(audio: Buffer, mime: string, context: VoiceContext, meta: VoiceMeta): Promise<VoiceResult> {
    const wait = this.gate.breaker.beforeCall();
    if (wait !== null) throw busy(wait);
    let raw;
    try {
      raw = await this.parser.parse({ audio, mime, context });
    } catch (e) {
      if (e instanceof VoiceBadOutput) this.gate.breaker.success(); // the provider answered
      else this.gate.breaker.failure();
      if (e instanceof HttpException || e instanceof VoiceBadOutput) throw e;
      this.log.warn(`provider crashed (${(e as Error)?.name ?? 'error'})`); // name only: a message or stack could embed request data
      throw providerError('client'); // unknown crash: not retried
    }
    this.gate.breaker.success();
    meta.tokens = raw.meta?.usage ?? meta.tokens;
    const g = guardOutput(raw);
    const out = sanitise(g.raw, context);
    out.warnings.push(...g.warnings);
    if (out.drafts.length === 0 && g.raw.transactions && (g.raw.transactions as unknown[]).length)
      throw new VoiceBadOutput('nothing usable after sanitise'); // every item unusable
    return out;
  }

  private async context(raw: unknown): Promise<VoiceContext> {
    let json: unknown;
    try {
      json = typeof raw === 'string' ? JSON.parse(raw) : undefined;
    } catch {
      json = undefined;
    }
    if (!json || typeof json !== 'object' || Array.isArray(json))
      throw coded(
        BadRequestException,
        'VOICE_BAD_CONTEXT',
        'The "context" field must be a JSON object',
      );
    const dto = plainToInstance(VoiceContextDto, json);
    const errors = await validate(dto, {
      whitelist: true,
      forbidNonWhitelisted: true,
      validationError: { target: false, value: false },
    });
    if (errors.length)
      throw coded(
        BadRequestException,
        'VOICE_BAD_CONTEXT',
        `Invalid context: ${errors.map((e) => e.property).join(', ')}`,
      );
    if (!todayInRange(dto.today, dto.tzOffsetMinutes, voiceClock.now()))
      throw coded(
        BadRequestException,
        'VOICE_BAD_CONTEXT',
        `Invalid context: today must be within the last ${MAX_PAST_DAYS} days`,
      );
    return dto;
  }
}
