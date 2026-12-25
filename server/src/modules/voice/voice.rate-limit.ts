import {
  CanActivate,
  ExecutionContext,
  HttpException,
  Injectable,
} from '@nestjs/common';
import { environment } from '../../config/environment.config';
import { VoiceMetrics } from './voice.gate';

const MIN = 60_000;
const HOUR = 3_600_000;
const DAY = 86_400_000;

export interface Limits {
  perMin: number;
  perHour: number;
  perDay: number;
}

/**
 * Per-user sliding windows (minute / hour / day), in memory. Every attempt counts, valid or not.
 * ponytail: per-process counters; with several server replicas the effective limit multiplies, move to the DB/Redis then.
 */
export class UserRateLimiter {
  private readonly hits = new Map<string, number[]>();
  constructor(public now: () => number = Date.now) {}

  /** Returns null when allowed (and records the hit), else the seconds to wait. */
  check(id: string, l: Limits): number | null {
    const now = this.now();
    const recent = (this.hits.get(id) ?? []).filter((t) => now - t < DAY);
    const win = (ms: number) => recent.filter((t) => now - t < ms);
    for (const [ms, max] of [
      [MIN, l.perMin],
      [HOUR, l.perHour],
      [DAY, l.perDay],
    ] as const) {
      const w = win(ms);
      if (w.length >= max) {
        this.hits.set(id, recent);
        return Math.max(1, Math.ceil((ms - (now - w[0])) / 1000));
      }
    }
    recent.push(now);
    this.hits.set(id, recent);
    if (this.hits.size > 10_000)
      for (const [k, v] of this.hits)
        if (!v.some((t) => now - t < DAY)) this.hits.delete(k);
    return null;
  }
}

/**
 * VOICE_RATE_PER_MIN (default 10), VOICE_RATE_PER_HOUR (60), VOICE_RATE_PER_DAY (100). Env is re-read per request so tests can tune it.
 * Runs after the JWT guard (needs req.user).
 */
@Injectable()
export class VoiceRateGuard implements CanActivate {
  readonly limiter = new UserRateLimiter();
  constructor(private readonly metrics: VoiceMetrics) {}

  canActivate(ctx: ExecutionContext): boolean {
    const req = ctx.switchToHttp().getRequest();
    const res = ctx.switchToHttp().getResponse();
    const v = environment.voice;
    const retry = this.limiter.check(String(req.user?.id ?? ''), {
      perMin: Number(process.env.VOICE_RATE_PER_MIN) || v.ratePerMin,
      perHour: Number(process.env.VOICE_RATE_PER_HOUR) || v.ratePerHour,
      perDay: Number(process.env.VOICE_RATE_PER_DAY) || v.ratePerDay,
    });
    if (retry === null) return true;
    res.setHeader('Retry-After', String(retry));
    this.metrics.record({ outcome: 'RATE_LIMITED', ms: 0, bytes: 0, seconds: null, model: environment.voice.model, retries: 0, drafts: 0, warnings: [], tokens: null, user: VoiceMetrics.userHash(req.user?.id), rid: String(req.id ?? '-') });
    throw new HttpException('Too many voice requests, try again later', 429);
  }
}
