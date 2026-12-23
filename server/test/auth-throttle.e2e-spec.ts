import { INestApplication } from '@nestjs/common';
import * as request from 'supertest';

// Must be set before AppModule is loaded (decorator reads it at import time).
process.env.THROTTLE_LIMIT = '4';
// eslint-disable-next-line @typescript-eslint/no-require-imports
const { boot, bearer, register } = require('./helpers');

describe('Throttling is per user for authenticated requests (e2e)', () => {
  let app: INestApplication;
  const get = (t?: string) => {
    const r = request(app.getHttpServer()).get('/users/profile');
    return t ? r.set(bearer(t)) : r;
  };
  beforeAll(async () => (app = await boot()));
  afterAll(async () => {
    delete process.env.THROTTLE_LIMIT;
    await app.close();
  });

  it('one user exhausting the limit does not throttle another user on the same IP', async () => {
    const a = (await register(app)).token; // registration is anonymous (IP bucket) - counted separately
    const b = (await register(app)).token;
    const rs: number[] = [];
    for (let i = 0; i < 6; i++) rs.push((await get(a)).status);
    expect(rs.slice(0, 4)).toEqual([200, 200, 200, 200]);
    expect(rs.slice(4)).toEqual([429, 429]);
    expect((await get(b)).status).toBe(200);
    // a forged token with someone else's id gets the IP bucket, not user a's
    expect((await get('garbage')).status).toBe(401);
  });
});
