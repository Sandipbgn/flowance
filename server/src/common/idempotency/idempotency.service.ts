import { Injectable } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { InjectRepository } from '@nestjs/typeorm';
import { createHash } from 'crypto';
import { LessThan, Repository } from 'typeorm';
import { IdempotencyKey } from './idempotency-key.entity';

const TTL_MS = 24 * 3600_000;
const STALE_IN_PROGRESS_MS = 60_000;

/** JSON with sorted keys so {a,b} and {b,a} hash the same. */
export function canonical(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(canonical).join(',')}]`;
  if (v && typeof v === 'object') {
    return `{${Object.keys(v as object)
      .sort()
      .map((k) => `${JSON.stringify(k)}:${canonical((v as Record<string, unknown>)[k])}`)
      .join(',')}}`;
  }
  return JSON.stringify(v) ?? 'null';
}

export const fingerprint = (method: string, path: string, body: unknown) =>
  createHash('sha256').update(`${method}\n${path}\n${canonical(body ?? {})}`).digest('hex');

export type Claim =
  | { kind: 'claimed' }
  | { kind: 'replay'; status: number; body: unknown }
  | { kind: 'mismatch' }
  | { kind: 'in_flight' };

@Injectable()
export class IdempotencyService {
  constructor(@InjectRepository(IdempotencyKey) private readonly repo: Repository<IdempotencyKey>) {}

  /** Atomic claim: INSERT ... ON CONFLICT DO NOTHING, so concurrent duplicates cannot both run. */
  async claim(userId: string, key: string, method: string, path: string, bodyHash: string, retry = true): Promise<Claim> {
    const ins: unknown[] = await this.repo.query(
      `INSERT INTO idempotency_keys ("userId", key, method, path, "bodyHash", state, "expiresAt")
       VALUES ($1, $2, $3, $4, $5, 'in_progress', $6) ON CONFLICT ("userId", key) DO NOTHING RETURNING id`,
      [userId, key, method, path, bodyHash, new Date(Date.now() + TTL_MS)],
    );
    if (ins.length) return { kind: 'claimed' };

    const row = await this.repo.findOne({ where: { userId, key } });
    if (!row) return retry ? this.claim(userId, key, method, path, bodyHash, false) : { kind: 'in_flight' };
    const age = Date.now() - row.createdAt.getTime();
    const dead = row.expiresAt.getTime() < Date.now() || (row.state === 'in_progress' && age > STALE_IN_PROGRESS_MS);
    if (dead && retry) {
      await this.repo.delete({ id: row.id });
      return this.claim(userId, key, method, path, bodyHash, false);
    }
    if (row.method !== method || row.path !== path || row.bodyHash !== bodyHash) return { kind: 'mismatch' };
    if (row.state === 'in_progress') return { kind: 'in_flight' };
    return { kind: 'replay', status: row.responseStatus ?? 200, body: row.responseBody };
  }

  complete(userId: string, key: string, status: number, body: unknown) {
    return this.repo.update({ userId, key }, { state: 'done', responseStatus: status, responseBody: body as never });
  }

  release(userId: string, key: string) {
    return this.repo.delete({ userId, key });
  }

  @Cron('30 3 * * *')
  async purge() {
    await this.repo.delete({ expiresAt: LessThan(new Date()) });
  }
}
