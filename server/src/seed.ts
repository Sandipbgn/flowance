/**
 * Demo data for local development: `npm run seed`.
 * Idempotent: deletes the demo user (all its data cascades) and recreates it.
 * Login: demo@flowance.app / Demo@1234
 */
import { NestFactory } from '@nestjs/core';
import { getRepositoryToken } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { AppModule } from './app.module';
import { User } from './modules/users/entities/user.entity';
import { CatalogService } from './modules/catalog/catalog.service';
import { ExpensesService } from './modules/expenses/expenses.service';
import { IncomeService } from './modules/income/income.service';
import { BudgetsService } from './modules/budgets/budgets.service';
import { NotificationsService } from './modules/notifications/notifications.service';

const EMAIL = 'demo@flowance.app';
const PASSWORD = 'Demo@1234';

async function main() {
  if (process.env.NODE_ENV === 'production') throw new Error('Refusing to seed in production');
  const app = await NestFactory.createApplicationContext(AppModule, { logger: ['error'] });
  const users = app.get<Repository<User>>(getRepositoryToken(User));
  const catalog = app.get(CatalogService);
  const expenses = app.get(ExpensesService);
  const income = app.get(IncomeService);
  const budgets = app.get(BudgetsService);

  await users.delete({ email: EMAIL });
  const user = await users.save(
    users.create({
      email: EMAIL, firstName: 'Demo', lastName: 'User', password: PASSWORD,
      isEmailVerified: true, dataPrivacyConsent: true, financialGoals: {},
      preferences: { currency: 'NPR', dateFormat: 'DD/MM/YYYY', theme: 'system' },
    }),
  );
  const uid = user.id;

  await catalog.createCategory(uid, { name: 'pets', type: 'expense' });
  await catalog.createCategory(uid, { name: 'side project', type: 'income' });
  await catalog.createMethod(uid, { name: 'esewa' });

  // Date `monthsAgo` months back, day clamped so we never create future dates.
  const now = new Date();
  const day = (monthsAgo: number, dom: number) => {
    const last = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - monthsAgo + 1, 0)).getUTCDate();
    let d = Math.min(dom, last);
    if (monthsAgo === 0) d = Math.min(d, now.getUTCDate());
    return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - monthsAgo, d)).toISOString().slice(0, 10);
  };

  // Amounts are in NPR (rupees): base figures x K.
  const K = 20;
  // [description, amount, category, day-of-month, payment method]
  type Row = [string, number, string, number, string];
  const monthly = (scale: number): Row[] => [
    ['Rent', 900, 'housing', 1, 'bank transfer'],
    ['Electricity & internet', 120 * scale, 'utilities', 5, 'bank transfer'],
    ['Groceries', 96.5 * scale, 'food', 3, 'card'],
    ['Restaurant', 58 * scale, 'food', 8, 'card'],
    ['Groceries', 88 * scale, 'food', 12, 'card'],
    ['Coffee & snacks', 41 * scale, 'food', 15, 'cash'],
    ['Weekend takeaway', 59 * scale, 'food', 17, 'esewa'],
    ['Bus pass', 45, 'transportation', 2, 'cash'],
    ['Fuel', 40 * scale, 'transportation', 10, 'card'],
    ['Cinema', 32, 'entertainment', 6, 'card'],
    ['Streaming subscriptions', 24, 'entertainment', 9, 'card'],
    ['Concert tickets', 72 * scale, 'entertainment', 14, 'card'],
    ['Pharmacy', 28, 'healthcare', 11, 'cash'],
    ['Dog food', 34, 'pets', 7, 'card'],
    ['Vet checkup', 30 * scale, 'pets', 13, 'card'],
  ];
  for (const [months, scale] of [[2, 0.8], [1, 0.95], [0, 1]] as const) {
    for (const [description, amount, category, dom, paymentMethod] of monthly(scale)) {
      if (months === 0 && dom > now.getUTCDate()) continue;
      await expenses.create(uid, {
        amount: Math.round(amount * K * 100) / 100, description, category, paymentMethod,
        date: day(months, dom), note: months === 0 ? 'seeded demo data' : undefined,
      });
    }
    await income.create(uid, { amount: 3500 * K, description: 'Monthly salary', category: 'salary', date: day(months, 1), receivingMethod: 'bank transfer' });
    if (months !== 0) await income.create(uid, { amount: (450 + months * 100) * K, description: 'Freelance project', category: 'freelance', date: day(months, 18), receivingMethod: 'bank transfer' });
  }
  await income.create(uid, { amount: 220 * K, description: 'Landing page for a friend', category: 'side project', date: day(0, 10), receivingMethod: 'esewa' });

  const m = now.getUTCMonth() + 1, y = now.getUTCFullYear();
  await budgets.create(uid, { amount: 300 * K, category: 'food', month: m, year: y });          // over the limit
  await budgets.create(uid, { amount: 150 * K, category: 'entertainment', month: m, year: y }); // near limit
  await budgets.create(uid, { amount: 200 * K, category: 'transportation', month: m, year: y }); // comfortable
  await budgets.create(uid, { amount: 100 * K, category: 'pets', month: m, year: y });
  await budgets.create(uid, { amount: 2500 * K, month: m, year: y });                           // overall

  await app.get(NotificationsService).generateFor(uid);
  await app.close();
  console.log(`Seeded ${EMAIL} / ${PASSWORD}`);
}

main().catch((e) => { console.error(e); process.exit(1); });
