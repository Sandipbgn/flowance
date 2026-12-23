import { Injectable } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { InjectRepository } from '@nestjs/typeorm';
import { createHash, randomUUID } from 'crypto';
import { IsNull, LessThan, Repository } from 'typeorm';
import { ClientInfo } from '../../common/security/client-info';
import { environment, toSeconds } from '../../config/environment.config';
import { Session } from './entities/session.entity';

const sha = (s: string) => createHash('sha256').update(s).digest('hex');
const refreshTtlMs = () => toSeconds(environment.jwtRefreshExpiresIn) * 1000;

export type RotateResult = 'ok' | 'reuse' | 'invalid';

@Injectable()
export class SessionsService {
  constructor(@InjectRepository(Session) private readonly repo: Repository<Session>) {}

  async create(userId: string, info: ClientInfo): Promise<{ sid: string; jti: string }> {
    const sid = randomUUID();
    const jti = randomUUID();
    await this.repo.insert({
      id: sid,
      userId,
      refreshJtiHash: sha(jti),
      ip: info.ip,
      userAgent: info.userAgent,
      expiresAt: new Date(Date.now() + refreshTtlMs()),
    });
    return { sid, jti };
  }

  /**
   * Swap the current refresh jti for a new one, atomically (`WHERE hash = presented`), so two parallel
   * refreshes with the same token cannot both win. A validly signed token that is NOT current = reuse.
   */
  async rotate(userId: string, sid: string, presentedJti: string): Promise<{ result: RotateResult; jti?: string }> {
    const s = await this.repo.findOne({ where: { id: sid, userId } });
    if (!s || s.revokedAt || s.expiresAt.getTime() < Date.now()) return { result: 'invalid' };
    const jti = randomUUID();
    const r = await this.repo.update(
      { id: sid, userId, refreshJtiHash: sha(presentedJti), revokedAt: IsNull() },
      { refreshJtiHash: sha(jti), lastUsedAt: new Date(), expiresAt: new Date(Date.now() + refreshTtlMs()) },
    );
    if (r.affected === 1) return { result: 'ok', jti };
    await this.revoke(userId, sid); // family compromised: kill it
    return { result: 'reuse' };
  }

  /** True if the session exists, belongs to the user, is not revoked and not expired. */
  async isActive(userId: string, sid: string): Promise<boolean> {
    const s = await this.repo.findOne({ where: { id: sid, userId }, select: ['id', 'revokedAt', 'expiresAt'] });
    return !!s && !s.revokedAt && s.expiresAt.getTime() > Date.now();
  }

  async revoke(userId: string, sid: string): Promise<boolean> {
    const r = await this.repo.update({ id: sid, userId, revokedAt: IsNull() }, { revokedAt: new Date() });
    return r.affected === 1;
  }

  async revokeAll(userId: string) {
    await this.repo.update({ userId, revokedAt: IsNull() }, { revokedAt: new Date() });
  }

  list(userId: string) {
    return this.repo.find({
      where: { userId, revokedAt: IsNull() },
      order: { lastUsedAt: 'DESC' },
      select: ['id', 'ip', 'userAgent', 'createdAt', 'lastUsedAt', 'expiresAt'],
    });
  }

  /** Expired sessions and sessions revoked >7 days ago. */
  @Cron('15 3 * * *')
  async purge() {
    await this.repo.delete({ expiresAt: LessThan(new Date()) });
    await this.repo.delete({ revokedAt: LessThan(new Date(Date.now() - 7 * 86400_000)) });
  }
}
