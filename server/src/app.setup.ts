import { INestApplication, ValidationPipe } from '@nestjs/common';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import { AllExceptionsFilter } from './common/filters/all-exceptions.filter';
import { requestLogger } from './common/logging/request-logger';

/** Shared by main.ts and e2e tests so both run the same request pipeline. */
export function configureApp(app: INestApplication) {
  app.use(requestLogger);
  app.useGlobalFilters(new AllExceptionsFilter());
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true, // unknown fields are a 400, never silently dropped
      transform: true,
      // No implicit conversion: it turned "false" into true and objects into "[object Object]". DTOs use explicit @Type/@Transform.
      validationError: { target: false, value: false }, // never echo the submitted object/values back
    }),
  );
}

export function setupSwagger(app: INestApplication) {
  const config = new DocumentBuilder()
    .setTitle('Flowance API')
    .setDescription('Personal finance tracker API')
    .setVersion('1.0')
    .addBearerAuth()
    .build();
  SwaggerModule.setup('api/docs', app, SwaggerModule.createDocument(app, config));
}
