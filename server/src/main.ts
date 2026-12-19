import { NestFactory } from '@nestjs/core';
import helmet from 'helmet';
import { AppModule } from './app.module';
import { configureApp, setupSwagger } from './app.setup';
import { environment } from './config/environment.config';

async function bootstrap() {
  const app = await NestFactory.create(AppModule);
  // 'upgrade-insecure-requests' would make browsers load Swagger's assets over https, which fails on plain-http hosts.
  app.use(helmet({ contentSecurityPolicy: { useDefaults: true, directives: { 'upgrade-insecure-requests': null } } }));
  // Browser clients: CORS_ORIGINS="https://app.example.com,https://example.com". In production no list means no browser origin is allowed.
  const origins = process.env.CORS_ORIGINS?.split(',').map((o) => o.trim()).filter(Boolean);
  app.enableCors({ origin: origins?.length ? origins : !environment.production });
  configureApp(app);
  // API docs are on in development; in production only when ENABLE_SWAGGER=true.
  if (!environment.production || process.env.ENABLE_SWAGGER === 'true') setupSwagger(app);
  await app.listen(process.env.PORT ?? 3000);
}
bootstrap();
