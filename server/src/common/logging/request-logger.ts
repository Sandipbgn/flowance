import { Logger } from '@nestjs/common';
import { randomUUID } from 'crypto';
import type { NextFunction, Request, Response } from 'express';

const log = new Logger('http');
const SAFE_ID = /^[A-Za-z0-9-]{8,64}$/;

/**
 * Sets req.id / X-Request-Id and logs one line per finished request.
 * Logged: method, route path WITHOUT query string, status, duration, user id.
 * Never read, so never logged: headers, body, query, IP, email, tokens.
 */
export function requestLogger(req: Request & { id?: string; user?: { id?: string } }, res: Response, next: NextFunction) {
  const incoming = req.headers['x-request-id'];
  req.id = typeof incoming === 'string' && SAFE_ID.test(incoming) ? incoming : randomUUID();
  res.setHeader('X-Request-Id', req.id);
  const t = process.hrtime.bigint();
  res.on('finish', () => {
    if (process.env.NODE_ENV === 'test') return;
    const ms = Number(process.hrtime.bigint() - t) / 1e6;
    log.log(`${req.method} ${req.originalUrl.split('?')[0].slice(0, 200)} ${res.statusCode} ${ms.toFixed(0)}ms user=${req.user?.id ?? '-'} rid=${req.id}`);
  });
  next();
}
