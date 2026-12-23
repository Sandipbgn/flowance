import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import * as request from 'supertest';

export async function boot(): Promise<INestApplication> {
  // Required lazily so a spec can set env (e.g. THROTTLE_LIMIT) before AppModule's decorators run.
  const { AppModule } = require('../src/app.module');
  const { configureApp } = require('../src/app.setup');
  const app = (await Test.createTestingModule({ imports: [AppModule] }).compile()).createNestApplication();
  configureApp(app);
  await app.init();
  return app;
}

export const PW = 'Tr0ub4dor&3-horse';
let n = 0;
export const uniq = (p: string) => `${p}${Date.now()}${n++}`;

export async function register(app: INestApplication, p = 'u', password = PW) {
  const email = `${uniq(p)}@test.dev`;
  const res = await request(app.getHttpServer())
    .post('/auth/register')
    .send({ email, firstName: 'T', lastName: 'U', password, dataPrivacyConsent: true })
    .expect(201);
  return { email, token: res.body.token as string, refreshToken: res.body.refreshToken as string, id: res.body.user.id as string };
}

export const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
