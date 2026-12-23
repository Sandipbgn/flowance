import { NestFactory } from '@nestjs/core';
import { NestExpressApplication } from '@nestjs/platform-express';
import helmet from 'helmet';
import { AppModule } from './app.module';
import { configureApp, setupSwagger } from './app.setup';
import { configureTrustProxy } from './common/security/trust-proxy';
import { environment } from './config/environment.config';

async function bootstrap() {
  // bodyParser off so the size limits below are explicit.
  const app = await NestFactory.create<NestExpressApplication>(AppModule, { bodyParser: false });
  app.disable('x-powered-by');
  configureTrustProxy(app); // only trusts the proxy hop(s) configured via env (see src/common/security/trust-proxy.ts)
  app.useBodyParser('json', { limit: '100kb' });
  app.useBodyParser('urlencoded', { limit: '10kb', extended: false });

  // API docs are on in development; in production only when ENABLE_SWAGGER=true.
  const swagger = !environment.production || process.env.ENABLE_SWAGGER === 'true';
  app.use(
    helmet(
      swagger
        // Swagger UI needs inline scripts/styles. 'upgrade-insecure-requests' would break it on plain-http hosts.
        ? { contentSecurityPolicy: { useDefaults: true, directives: { 'upgrade-insecure-requests': null } } }
        // Pure JSON API: nothing may be loaded or framed.
        : { contentSecurityPolicy: { useDefaults: false, directives: { defaultSrc: ["'none'"], frameAncestors: ["'none'"] } } },
    ),
  );

  // Browser clients: CORS_ORIGINS="https://app.example.com,https://example.com". In production no list means no browser origin is allowed.
  // The mobile app is not a browser and needs no CORS.
  const origins = process.env.CORS_ORIGINS?.split(',').map((o) => o.trim()).filter(Boolean);
  app.enableCors({
    origin: origins?.length ? origins : !environment.production,
    methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Authorization', 'Content-Type', 'Idempotency-Key', 'X-Request-Id'],
    exposedHeaders: ['X-Request-Id'],
    credentials: false, // tokens travel in the Authorization header, not cookies
    maxAge: 600,
  });

  configureApp(app);
  if (swagger) setupSwagger(app);
  app.enableShutdownHooks(); // SIGTERM from Docker: stop accepting, drain, close the DB pool

  await app.listen(process.env.PORT ?? 3000);
  const server = app.getHttpServer();
  server.requestTimeout = 30_000; // whole request must arrive within 30s
  server.headersTimeout = 15_000;
  server.keepAliveTimeout = 65_000; // longer than the proxy's idle timeout, avoids 502 races
}
bootstrap();
