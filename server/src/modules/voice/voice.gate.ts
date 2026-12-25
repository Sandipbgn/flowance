import { Injectable, Logger, ServiceUnavailableException, UnprocessableEntityException } from '@nestjs/common';
import { createHash } from 'crypto';
import { coded } from '../../common/coded-exception';
import { environment } from '../../config/environment.config';
import { VoiceResult } from './voice.types';

/**
 * Process-wide protection of the paid provider: concurrency cap, daily request budget, circuit breaker; plus the in-memory
 * idempotency cache and metrics. Everything here is volatile on purpose (nothing private is persisted).
 * ponytail: per-process counters; with several server replicas every limit multiplies by the replica count, move to Redis/DB then.
 */

/** 503 VOICE_BUSY with a Retry-After (the controller copies `retryAfter` into the header). */
export class VoiceBusyException extends ServiceUnavailableException {
  constructor(readonly retryAfter: number) {
    super({
      message: 'Voice is busy right now, please try again in a moment',
      code: 'VOICE_BUSY',
      retryAfter,
    });
  }
}
export const busy = (secs: number) => new VoiceBusyException(Math.max(1, Math.ceil(secs)));

export const BREAKER_THRESHOLD = 5;
export const BREAKER_OPEN_MS = 60_000;

/** closed -> (5 consecutive failures) -> open 60 s -> half-open: exactly one probe -> success closes, failure re-opens. */
export class CircuitBreaker {
  state: 'closed' | 'open' | 'half-open' = 'closed';
  private fails = 0;
  private openUntil = 0;
  private probing = false;
  constructor(
    public now: () => number = Date.now,
    private readonly threshold = BREAKER_THRESHOLD,
    private readonly openMs = BREAKER_OPEN_MS,
  ) {}

  /** Seconds to wait if a call would be refused right now, else null. Never changes state. */
  peek(): number | null {
    if (this.state === 'open' && this.now() < this.openUntil) return (this.openUntil - this.now()) / 1000;
    if (this.state === 'half-open' && this.probing) return 1;
    return null;
  }
  /** Call before every provider request. Null = go ahead (the caller MUST then report success() or failure()). */
  beforeCall(): number | null {
    const wait = this.peek();
    if (wait !== null) return wait;
    if (this.state === 'open') this.state = 'half-open';
    if (this.state === 'half-open') this.probing = true;
    return null;
  }
  success() {
    this.state = 'closed';
    this.fails = 0;
    this.probing = false;
  }
  failure() {
    this.probing = false;
    if (this.state === 'half-open' || ++this.fails >= this.threshold) {
      this.state = 'open';
      this.openUntil = this.now() + this.openMs;
    }
  }
}

const utcDay = (ms: number) => new Date(ms).toISOString().slice(0, 10);

@Injectable()
export class VoiceGate {
  now: () => number = Date.now;
  readonly limits = {
    maxConcurrent: environment.voice.maxConcurrent,
    dailyBudget: environment.voice.dailyBudget,
  };
  readonly breaker = new CircuitBreaker(() => this.now());
  inFlight = 0;
  private day = '';
  used = 0;

  /**
   * Admission for one request that is about to pay for the provider. Throws 503 VOICE_BUSY when the breaker is open, the daily
   * budget is spent or too many are running. Returns the release function (call in `finally`).
   */
  admit(): () => void {
    const wait = this.breaker.peek();
    if (wait !== null) throw busy(wait);
    const now = this.now();
    if (this.day !== utcDay(now)) {
      this.day = utcDay(now);
      this.used = 0;
    }
    if (this.used >= this.limits.dailyBudget) {
      const midnight = Date.parse(this.day) + 86_400_000;
      throw busy((midnight - now) / 1000);
    }
    if (this.inFlight >= this.limits.maxConcurrent) throw busy(5);
    this.used++;
    this.inFlight++;
    let released = false;
    return () => {
      if (!released) {
        released = true;
        this.inFlight--;
      }
    };
  }
}

/** Same key + same audio within the TTL: no second provider call. Never stored anywhere but this process's memory. */
@Injectable()
export class VoiceIdempotency {
  now: () => number = Date.now;
  ttlMs = 120_000;
  maxEntries = 500;
  private readonly map = new Map<string, { hash: string; expires: number; promise: Promise<VoiceResult> }>();

  static hash(audio: Buffer) {
    return createHash('sha256').update(audio).digest('hex');
  }

  /** `replayed` is true when the result came from the cache or from a request that was already running. */
  async run(userId: string, key: string, hash: string, fn: () => Promise<VoiceResult>): Promise<{ result: VoiceResult; replayed: boolean }> {
    const now = this.now();
    for (const [k, e] of this.map) if (e.expires <= now) this.map.delete(k);
    const id = `${userId}:${key}`;
    const hit = this.map.get(id);
    if (hit) {
      if (hit.hash !== hash)
        throw coded(UnprocessableEntityException, 'IDEMPOTENCY_KEY_REUSED', 'This Idempotency-Key was already used with a different recording');
      return { result: await hit.promise, replayed: true };
    }
    if (this.map.size >= this.maxEntries) this.map.delete(this.map.keys().next().value as string); // oldest first
    const entry = { hash, expires: Infinity, promise: fn() };
    this.map.set(id, entry);
    try {
      const result = await entry.promise;
      entry.expires = this.now() + this.ttlMs;
      return { result, replayed: false };
    } catch (e) {
      if (this.map.get(id) === entry) this.map.delete(id); // failures are never cached: the retry must run
      throw e;
    }
  }
}

const BUCKETS = [500, 1000, 2000, 5000, 10_000, 20_000, 60_000];

export interface OutcomeLog {
  outcome: string;
  ms: number;
  bytes: number;
  seconds: number | null;
  model: string;
  retries: number;
  drafts: number;
  warnings: string[];
  tokens: { prompt?: number; output?: number; total?: number } | null;
  user: string; // hash, never the id/email
  rid: string;
}

/** Counters by outcome + latency histogram, in process. Also writes the single `voice.outcome` log line (numbers and codes only). */
@Injectable()
export class VoiceMetrics {
  private readonly log = new Logger('voice');
  readonly outcomes: Record<string, number> = {};
  retries = 0;
  readonly latency = { le: BUCKETS, counts: new Array(BUCKETS.length + 1).fill(0), sumMs: 0, count: 0 };

  static userHash(id: unknown) {
    return createHash('sha256').update(`voice:${String(id ?? '')}`).digest('hex').slice(0, 12);
  }

  record(o: OutcomeLog) {
    this.outcomes[o.outcome] = (this.outcomes[o.outcome] ?? 0) + 1;
    this.retries += o.retries;
    let i = BUCKETS.findIndex((b) => o.ms <= b);
    if (i < 0) i = BUCKETS.length;
    this.latency.counts[i]++;
    this.latency.sumMs += o.ms;
    this.latency.count++;
    // Fixed fields only. Never pass anything model- or user-authored in here (transcript, notes, context, provider bodies).
    this.log.log(`voice.outcome ${JSON.stringify(o)}`);
    if (this.latency.count % 100 === 0) this.log.log(`voice.metrics ${JSON.stringify(this.snapshot())}`);
  }

  snapshot() {
    return { outcomes: { ...this.outcomes }, retries: this.retries, latency: { ...this.latency, counts: [...this.latency.counts] } };
  }
}
