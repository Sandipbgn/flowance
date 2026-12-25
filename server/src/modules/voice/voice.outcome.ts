import { CallHandler, ExecutionContext, HttpException, Injectable, NestInterceptor } from '@nestjs/common';
import { catchError, Observable, tap, throwError } from 'rxjs';
import { environment } from '../../config/environment.config';
import { VoiceMetrics } from './voice.gate';
import { newMeta } from './voice.service';

/**
 * Outermost interceptor of POST /voice/parse: starts the clock, hands the service a meta object, and emits exactly one
 * `voice.outcome` line + metric for every request that gets past the guards (success, upload errors, service errors).
 * Also copies a VOICE_BUSY `retryAfter` into the Retry-After header. Reads no body, transcript or context.
 */
@Injectable()
export class VoiceOutcomeInterceptor implements NestInterceptor {
  constructor(private readonly metrics: VoiceMetrics) {}

  intercept(ctx: ExecutionContext, next: CallHandler): Observable<unknown> {
    const req = ctx.switchToHttp().getRequest();
    const res = ctx.switchToHttp().getResponse();
    const meta = (req.voiceMeta = newMeta());
    const t = process.hrtime.bigint();
    const emit = (outcome: string) =>
      this.metrics.record({
        outcome,
        ms: Math.round(Number(process.hrtime.bigint() - t) / 1e6),
        bytes: meta.bytes,
        seconds: meta.seconds,
        model: environment.voice.model,
        retries: meta.retries,
        drafts: meta.drafts,
        warnings: meta.warnings,
        tokens: meta.tokens,
        user: VoiceMetrics.userHash(req.user?.id),
        rid: String(req.id ?? '-'),
      });
    return next.handle().pipe(
      tap(() => emit(meta.replayed ? 'replayed' : 'ok')),
      catchError((e) => {
        const body = e instanceof HttpException ? (e.getResponse() as any) : null;
        if (typeof body?.retryAfter === 'number') res.setHeader('Retry-After', String(body.retryAfter));
        emit(typeof body?.code === 'string' ? body.code : e instanceof HttpException ? `HTTP_${e.getStatus()}` : 'ERROR');
        return throwError(() => e);
      }),
    );
  }
}
