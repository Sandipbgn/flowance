import { Injectable } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { ThrottlerGuard } from '@nestjs/throttler';
import { environment } from '../../config/environment.config';

const jwt = new JwtService();

/** Tracker key: `u:<userId>` for a verified access token, else `ip:<ip>`. */
export function throttleKey(req: { headers?: Record<string, any>; ip?: string }): string {
  const m = /^Bearer (.+)$/i.exec(req.headers?.authorization ?? '');
  if (m) {
    try {
      const p = jwt.verify(m[1], {
        secret: environment.jwtSecret,
        algorithms: ['HS256'],
        issuer: environment.jwtIssuer,
        audience: environment.jwtAudience,
      });
      if (p.sub) return `u:${p.sub}`;
    } catch {
      /* invalid token: fall through to IP */
    }
  }
  return `ip:${req.ip}`;
}

/**
 * Throttle by user id when the request carries a valid access token, else by IP.
 * The token is verified (HMAC, no DB): an unverified `sub` would let anyone burn another user's bucket.
 * This global guard runs before the route's JwtAuthGuard, so req.user does not exist yet.
 */
@Injectable()
export class UserThrottlerGuard extends ThrottlerGuard {
  protected async getTracker(req: Record<string, any>): Promise<string> {
    return throttleKey(req);
  }
}
