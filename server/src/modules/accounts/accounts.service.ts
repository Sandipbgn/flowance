import { BadRequestException, ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { coded } from '../../common/coded-exception';
import { Account } from './entities/account.entity';
import { CreateAccountDto, UpdateAccountDto } from './dto/account.dto';

const MAX_ACCOUNTS = 50;

// balance = opening + income - expense + transfers in - transfers out, summed in Postgres numeric (exact), every subquery scoped to the user.
const SELECT = `
  SELECT a.id, a.name, a.type, a.archived, a."openingBalance"::text AS "openingBalance",
    (a."openingBalance"
      + COALESCE((SELECT SUM(i.amount) FROM incomes i WHERE i."accountId" = a.id AND i."userId" = a."userId"), 0)
      - COALESCE((SELECT SUM(e.amount) FROM expenses e WHERE e."accountId" = a.id AND e."userId" = a."userId"), 0)
      + COALESCE((SELECT SUM(t.amount) FROM transfers t WHERE t."toAccountId" = a.id AND t."userId" = a."userId"), 0)
      - COALESCE((SELECT SUM(t.amount) FROM transfers t WHERE t."fromAccountId" = a.id AND t."userId" = a."userId"), 0)
    )::text AS balance
  FROM accounts a
  WHERE a."userId" = $1 AND ($2::uuid IS NULL OR a.id = $2)
  ORDER BY a.archived, a."createdAt"`;

@Injectable()
export class AccountsService {
  constructor(@InjectRepository(Account) private readonly repo: Repository<Account>) {}

  async list(userId: string, id: string | null = null) {
    const rows: any[] = await this.repo.query(SELECT, [userId, id]);
    return rows.map((r) => ({ ...r, openingBalance: Number(r.openingBalance), balance: Number(r.balance) }));
  }

  async findOne(userId: string, id: string) {
    const [a] = await this.list(userId, id);
    if (!a) throw new NotFoundException(`Account with ID ${id} not found`);
    return a;
  }

  /** For other modules: the account must exist and belong to the user (400 otherwise). */
  async assertOwned(userId: string, id?: string | null) {
    if (id && !(await this.repo.exists({ where: { id, userId } }))) throw coded(BadRequestException, 'UNKNOWN_ACCOUNT', 'Unknown account');
  }

  private async assertNameFree(userId: string, name: string, exceptId?: string) {
    const clash = await this.repo
      .createQueryBuilder('a')
      .where('a.userId = :userId AND lower(a.name) = lower(:name)', { userId, name })
      .andWhere(exceptId ? 'a.id != :exceptId' : '1=1', { exceptId })
      .getExists();
    if (clash) throw coded(ConflictException, 'NAME_TAKEN', 'An account with this name already exists');
  }

  async create(userId: string, dto: CreateAccountDto) {
    if ((await this.repo.countBy({ userId })) >= MAX_ACCOUNTS) throw coded(BadRequestException, 'LIMIT_REACHED', `At most ${MAX_ACCOUNTS} accounts`);
    await this.assertNameFree(userId, dto.name);
    const a = await this.repo.save(this.repo.create({ ...dto, userId }));
    return this.findOne(userId, a.id);
  }

  async update(userId: string, id: string, dto: UpdateAccountDto) {
    const a = await this.repo.findOne({ where: { id, userId } });
    if (!a) throw new NotFoundException(`Account with ID ${id} not found`);
    if (dto.name) await this.assertNameFree(userId, dto.name, id);
    await this.repo.save(Object.assign(a, dto));
    return this.findOne(userId, id);
  }

  async remove(userId: string, id: string) {
    const a = await this.repo.findOne({ where: { id, userId } });
    if (!a) throw new NotFoundException(`Account with ID ${id} not found`);
    const [{ used }] = await this.repo.query(
      `SELECT (EXISTS (SELECT 1 FROM expenses WHERE "accountId" = $1 AND "userId" = $2)
            OR EXISTS (SELECT 1 FROM incomes WHERE "accountId" = $1 AND "userId" = $2)
            OR EXISTS (SELECT 1 FROM transfers WHERE ("fromAccountId" = $1 OR "toAccountId" = $1) AND "userId" = $2)) AS used`,
      [id, userId],
    );
    if (used) throw coded(ConflictException, 'ACCOUNT_HAS_HISTORY', 'Account has transactions or transfers; archive it instead');
    await this.repo.remove(a); // remove (not delete): the sync subscriber writes the tombstone
  }
}
