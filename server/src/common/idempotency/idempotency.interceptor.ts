import {
  BadRequestException,
  CallHandler,
  ConflictException,
  ExecutionContext,
  HttpException,
  Injectable,
  NestInterceptor,
  UnprocessableEntityException,
} from '@nestjs/common';
import { instanceToPlain } from 'class-transformer';
import { Observable, catchError, from, map, mergeMap, of, throwError } from 'rxjs';
import { fingerprint, IdempotencyService } from './idempotency.service';

const KEY_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// Deterministic client errors are replayed; these are transient and must be retryable.
const NOT_CACHED = new Set([408, 429]);

/** Status Nest will send for a successful handler (it applies it after interceptors run). */
const successStatus = (ctx: ExecutionContext, method: string): number =>
  Reflect.getMetadata('__httpCode__', ctx.getHandler()) ?? (method === 'POST' ? 201 : 200);

/** Honours an optional `Idempotency-Key` header (D6). Header absent → no-op (old clients). Runs after the auth guard. */
@Injectable()
export class IdempotencyInterceptor implements NestInterceptor {
  constructor(private readonly svc: IdempotencyService) {}

  async intercept(ctx: ExecutionContext, next: CallHandler): Promise<Observable<unknown>> {
    const req = ctx.switchToHttp().getRequest();
    const res = ctx.switchToHttp().getResponse();
    const raw = req.headers['idempotency-key'];
    if (raw === undefined) return next.handle();
    const userId: string | undefined = req.user?.id;
    if (!userId) return next.handle(); // per-user scope needs a user
    if (typeof raw !== 'string' || raw.length > 64 || !KEY_RE.test(raw)) {
      throw new BadRequestException('Idempotency-Key must be a UUID');
    }
    const path = String(req.originalUrl ?? req.url).split('?')[0];
    const c = await this.svc.claim(userId, raw, req.method, path, fingerprint(req.method, path, req.body));
    if (c.kind === 'mismatch') throw new UnprocessableEntityException('Idempotency-Key was already used with a different request');
    if (c.kind === 'in_flight') throw new ConflictException('A request with this Idempotency-Key is still being processed');
    if (c.kind === 'replay') {
      res.setHeader('Idempotent-Replayed', 'true');
      if (c.status >= 400) throw new HttpException(c.body as object, c.status);
      return of(c.body);
    }
    const status = successStatus(ctx, req.method);
    return next.handle().pipe(
      // Stored as plain JSON so @Exclude'd fields never reach the table and a replay equals the first response.
      mergeMap((body) =>
        from(this.svc.complete(userId, raw, status, JSON.parse(JSON.stringify(instanceToPlain(body) ?? null)))).pipe(map(() => body)),
      ),
      catchError((e) => {
        const s = e instanceof HttpException ? e.getStatus() : 500;
        const settle =
          s >= 400 && s < 500 && !NOT_CACHED.has(s)
            ? this.svc.complete(userId, raw, s, (e as HttpException).getResponse())
            : this.svc.release(userId, raw); // 5xx / unknown: the client may retry
        return from(settle.catch(() => undefined)).pipe(mergeMap(() => throwError(() => e)));
      }),
    );
  }
}
