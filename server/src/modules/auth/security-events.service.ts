import { Injectable } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { InjectRepository } from '@nestjs/typeorm';
import { LessThan, Repository } from 'typeorm';
import { ClientInfo } from '../../common/security/client-info';
import { SecurityEvent, SecurityEventType } from './entities/security-event.entity';

const RETENTION_DAYS = 90;

@Injectable()
export class SecurityEventsService {
  constructor(@InjectRepository(SecurityEvent) private readonly repo: Repository<SecurityEvent>) {}

  async record(userId: string, type: SecurityEventType, info?: ClientInfo) {
    try {
      await this.repo.insert({ userId, type, ip: info?.ip ?? null, userAgent: info?.userAgent ?? null });
    } catch {
      /* auditing must never break the request */
    }
  }

  recent(userId: string) {
    return this.repo.find({
      where: { userId },
      order: { createdAt: 'DESC' },
      take: 50,
      select: ['id', 'type', 'ip', 'userAgent', 'createdAt'],
    });
  }

  @Cron('45 3 * * *')
  async purge() {
    await this.repo.delete({ createdAt: LessThan(new Date(Date.now() - RETENTION_DAYS * 86400_000)) });
  }
}
