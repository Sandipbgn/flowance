import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { ValidationPipe } from '@nestjs/common';
import { Logger } from '@nestjs/common';

async function bootstrap() {
  const app = await NestFactory.create(AppModule);
  const logger = new Logger('API');

  // Enable CORS
  app.enableCors();

  // Set global prefix for all routes to match the API prefix in mobile app
  app.setGlobalPrefix('api');

  // Global validation pipe
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      transform: true,
    }),
  );

  // API request logging middleware
  app.use((req, res, next) => {
    const { method, originalUrl, body, query, params } = req;
    logger.log(`${method} ${originalUrl} - Request`);

    // Log request body but mask sensitive information
    if (body && typeof body === 'object' && Object.keys(body).length > 0) {
      const sanitizedBody = { ...body };
      if (sanitizedBody.password) sanitizedBody.password = '******';
      if (sanitizedBody.currentPassword)
        sanitizedBody.currentPassword = '******';
      if (sanitizedBody.newPassword) sanitizedBody.newPassword = '******';
      logger.debug(`Request Body: ${JSON.stringify(sanitizedBody)}`);
    }

    // Track response
    const originalSend = res.send;
    res.send = function (body) {
      logger.log(
        `${method} ${originalUrl} - Response Status: ${res.statusCode}`,
      );

      // Log response body for errors
      if (res.statusCode >= 400) {
        logger.error(`Response Error: ${body}`);
      }

      return originalSend.call(this, body);
    };

    next();
  });

  await app.listen(process.env.PORT ?? 3000, '0.0.0.0');
  logger.log(`Application is running on port: ${process.env.PORT ?? 3000}`);
}
bootstrap();
