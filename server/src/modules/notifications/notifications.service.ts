import type { QueryDeepPartialEntity } from 'typeorm/query-builder/QueryPartialEntity';
import { Injectable, Logger, NotFoundException } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { InjectRepository } from '@nestjs/typeorm';
import { IsNull, Repository } from 'typeorm';
import { Notification } from './notification.entity';
import { User } from '../users/entities/user.entity';
import { UsersService } from '../users/users.service';
import { AnalyticsService } from '../analytics/analytics.service';
import { periodRange } from '../../common/period';
import { PaginationDto, page } from '../../common/dto/pagination.dto';

@Injectable()
export class NotificationsService {
  private readonly log = new Logger(NotificationsService.name);

  constructor(
    @InjectRepository(Notification) private readonly repo: Repository<Notification>,
    @InjectRepository(User) private readonly users: Repository<User>,
    private readonly usersService: UsersService,
    private readonly analytics: AnalyticsService,
  ) {}

  /** Daily 08:00 server time: create budget alerts and the monthly summary reminder for every user. */
  // ponytail: sequential loop over all users; fan out to a queue if the user base grows.
  @Cron('0 8 * * *')
  async generateForAll() {
    for (const { id } of await this.users.find({ select: { id: true }, where: { isActive: true } })) {
      await this.generateFor(id).catch((e) => this.log.error(`user ${id}: ${e.message}`));
    }
  }

  /** Idempotent: events that already have a row (same key) are skipped, so read state is kept. */
  async generateFor(userId: string) {
    const prefs = await this.usersService.getPreferences(userId);
    const now = new Date();
    const rows: Omit<Notification, 'id' | 'user' | 'createdAt' | 'readAt'>[] = [];
    if (prefs.notifications.budgetAlerts) {
      for (const a of await this.analytics.budgetAlerts(userId, now.getUTCFullYear(), now.getUTCMonth() + 1)) {
        const { budgetId } = a.data as { budgetId: string };
        rows.push({ userId, key: `budget:${budgetId}:${a.type}`, type: a.type, severity: a.severity, message: a.message, data: a.data as Record<string, unknown> });
      }
    }
    if (prefs.notifications.summaryReminders) {
      const last = periodRange('monthly', now, -1);
      const t = await this.analytics.rangeTotals(userId, last);
      rows.push({
        userId, key: `summary:${last.start.slice(0, 7)}`, type: 'summary_reminder', severity: 'info',
        message: `Last month you earned ${t.totalIncome} and spent ${t.totalExpenses} ${prefs.currency}.`,
        data: { range: last, ...t },
      });
    }
    if (rows.length) await this.repo.createQueryBuilder().insert().values(rows as QueryDeepPartialEntity<Notification>[]).orIgnore().execute();
  }

  async list(userId: string, unreadOnly = false, p: PaginationDto = {}) {
    await this.generateFor(userId);
    return this.repo.find({
      where: { userId, ...(unreadOnly ? { readAt: IsNull() } : {}) },
      order: { createdAt: 'DESC', id: 'ASC' },
      ...page(p),
    });
  }

  async markRead(userId: string, id: string) {
    const n = await this.repo.findOne({ where: { id, userId } });
    if (!n) throw new NotFoundException('Notification not found');
    n.readAt ??= new Date();
    return this.repo.save(n);
  }

  async markAllRead(userId: string) {
    await this.repo.update({ userId, readAt: IsNull() }, { readAt: new Date() });
  }
}
