import { Module } from '@nestjs/common';
import { ScheduleModule } from '@nestjs/schedule';
import { ConfigModule } from '@nestjs/config';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { ThrottlerModule } from '@nestjs/throttler';
import { UserThrottlerGuard } from './common/security/user-throttler.guard';
import { IdempotencyModule } from './common/idempotency/idempotency.module';
import { ClassSerializerInterceptor } from '@nestjs/common';

import { AppController } from './app.controller';
import { AppService } from './app.service';
import { DatabaseModule } from './config/database.module';
import { AuthModule } from './modules/auth/auth.module';
import { UsersModule } from './modules/users/users.module';
import { ExpensesModule } from './modules/expenses/expenses.module';
import { IncomeModule } from './modules/income/income.module';
import { CatalogModule } from './modules/catalog/catalog.module';
import { BudgetsModule } from './modules/budgets/budgets.module';
import { AnalyticsModule } from './modules/analytics/analytics.module';
import { AccountsModule } from './modules/accounts/accounts.module';
import { TransfersModule } from './modules/transfers/transfers.module';
import { MetaModule } from './modules/meta/meta.module';
import { GoalsModule } from './modules/goals/goals.module';
import { SyncModule } from './modules/sync/sync.module';
import { AttachmentsModule } from './modules/attachments/attachments.module';
import { VoiceModule } from './modules/voice/voice.module';
import { NotificationsModule } from './modules/notifications/notifications.module';

@Module({
  imports: [
    ConfigModule.forRoot({
      isGlobal: true,
    }),
    ScheduleModule.forRoot(),
    // 120 requests/minute per user (or per IP when anonymous); login/register are tighter (see AuthController).
    // THROTTLE_LIMIT overrides (tests).
    ThrottlerModule.forRoot([{ ttl: 60_000, limit: Number(process.env.THROTTLE_LIMIT) || (process.env.NODE_ENV === 'test' ? 100000 : 120) }]),
    DatabaseModule,
    IdempotencyModule,
    AuthModule,
    UsersModule,
    CatalogModule,
    ExpensesModule,
    IncomeModule,
    BudgetsModule,
    AnalyticsModule,
    NotificationsModule,
    AccountsModule,
    TransfersModule,
    MetaModule,
    GoalsModule,
    SyncModule,
    AttachmentsModule,
    VoiceModule,
  ],
  controllers: [AppController],
  providers: [
    AppService,
    { provide: APP_GUARD, useClass: UserThrottlerGuard },
    {
      provide: APP_INTERCEPTOR,
      useClass: ClassSerializerInterceptor,
    },
  ],
})
export class AppModule {}
