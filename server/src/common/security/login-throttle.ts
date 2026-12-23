import { HttpException, HttpStatus, Injectable } from '@nestjs/common';

export const LOGIN_FREE_FAILURES = 5;
const BASE_DELAY_MS = 30_000;
const MAX_DELAY_MS = 15 * 60_000;
const IDLE_MS = 60 * 60_000;

interface Entry {
  fails: number;
  blockedUntil: number;
  last: number;
}

/**
 * Per-(email, IP) failed-login brake with exponential delay (D7). In memory: fine for one instance,
 * ponytail: move to Redis if the API runs >1 instance.
 */
@Injectable()
export class LoginThrottle {
  private readonly entries = new Map<string, Entry>();

  private key(email: string, ip: string | null) {
    return `${email.toLowerCase()}|${ip ?? ''}`;
  }

  /** Throws 429 with Retry-After while blocked. */
  check(email: string, ip: string | null, now = Date.now()) {
    this.sweep(now);
    const e = this.entries.get(this.key(email, ip));
    if (e && e.blockedUntil > now) {
      const secs = Math.ceil((e.blockedUntil - now) / 1000);
      throw new HttpException(
        { statusCode: 429, message: 'Too many failed attempts. Try again later.', retryAfter: secs },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
  }

  fail(email: string, ip: string | null, now = Date.now()) {
    const k = this.key(email, ip);
    const e = this.entries.get(k) ?? { fails: 0, blockedUntil: 0, last: now };
    e.fails++;
    e.last = now;
    if (e.fails >= LOGIN_FREE_FAILURES) {
      e.blockedUntil = now + Math.min(MAX_DELAY_MS, BASE_DELAY_MS * 2 ** (e.fails - LOGIN_FREE_FAILURES));
    }
    this.entries.set(k, e);
  }

  success(email: string, ip: string | null) {
    this.entries.delete(this.key(email, ip));
  }

  private sweep(now: number) {
    if (this.entries.size < 1000) return;
    for (const [k, e] of this.entries) if (now - e.last > IDLE_MS && e.blockedUntil < now) this.entries.delete(k);
  }
}
