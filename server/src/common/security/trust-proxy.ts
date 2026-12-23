import { INestApplication } from '@nestjs/common';

/**
 * Trust exactly the reverse-proxy hops in front of us (Caddy = 1) so req.ip is the real client.
 * More hops than really exist lets clients spoof X-Forwarded-For. Call once in main.ts after NestFactory.create.
 */
export function configureTrustProxy(app: INestApplication) {
  const hops = Number(process.env.TRUST_PROXY_HOPS ?? (process.env.NODE_ENV === 'production' ? 1 : 0));
  if (!Number.isInteger(hops) || hops < 0 || hops > 3) throw new Error('TRUST_PROXY_HOPS must be an integer 0-3');
  (app.getHttpAdapter().getInstance() as { set(k: string, v: unknown): void }).set('trust proxy', hops || false);
}
