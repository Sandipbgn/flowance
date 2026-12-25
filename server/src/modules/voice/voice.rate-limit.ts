import {
  CanActivate,
  ExecutionContext,
  HttpException,
  Injectable,
} from '@nestjs/common';

/**
 * Per-user cost control for /voice/parse: VOICE_RATE_PER_MIN (default 10) and VOICE_RATE_PER_HOUR (default 60), in memory.
 * Runs after the JWT guard (needs req.user). Every attempt counts, valid or not, so a bad-request loop cannot bypass it.
 * ponytail: per-process counters; with several server replicas the effective limit multiplies, move to the DB/Redis then.
 */
@Injectable()
export class VoiceRateGuard implements CanActivate {
  private readonly hits = new Map<string, number[]>();

  canActivate(ctx: ExecutionContext): boolean {
    const req = ctx.switchToHttp().getRequest();
    const res = ctx.switchToHttp().getResponse();
    const id = String(req.user?.id ?? '');
    const perMin =
      Number(process.env.VOICE_RATE_PER_MIN) ||
      (process.env.NODE_ENV === 'test' ? 100000 : 10);
    const perHour =
      Number(process.env.VOICE_RATE_PER_HOUR) ||
      (process.env.NODE_ENV === 'test' ? 100000 : 60);
    const now = Date.now();
    const recent = (this.hits.get(id) ?? []).filter((t) => now - t < 3_600_000);
    const inMin = recent.filter((t) => now - t < 60_000);
    if (inMin.length >= perMin || recent.length >= perHour) {
      const retry =
        inMin.length >= perMin
          ? Math.ceil((60_000 - (now - inMin[0])) / 1000)
          : Math.ceil((3_600_000 - (now - recent[0])) / 1000);
      res.setHeader('Retry-After', String(Math.max(1, retry)));
      this.hits.set(id, recent);
      throw new HttpException('Too many voice requests, try again later', 429);
    }
    recent.push(now);
    this.hits.set(id, recent);
    if (this.hits.size > 10_000)
      for (const [k, v] of this.hits)
        if (!v.some((t) => now - t < 3_600_000)) this.hits.delete(k);
    return true;
  }
}
