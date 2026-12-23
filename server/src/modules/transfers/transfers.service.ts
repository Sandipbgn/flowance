import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { Transfer } from './entities/transfer.entity';
import { CreateTransferDto, TransferFilterDto, UpdateTransferDto } from './dto/transfer.dto';
import { AccountsService } from '../accounts/accounts.service';
import { assertRange } from '../../common/date-range';
import { page } from '../../common/dto/pagination.dto';

@Injectable()
export class TransfersService {
  constructor(
    @InjectRepository(Transfer) private readonly repo: Repository<Transfer>,
    private readonly accounts: AccountsService,
  ) {}

  private async validate(userId: string, t: { fromAccountId: string; toAccountId: string }) {
    if (t.fromAccountId === t.toAccountId) throw new BadRequestException('Source and destination accounts must differ');
    await this.accounts.assertOwned(userId, t.fromAccountId);
    await this.accounts.assertOwned(userId, t.toAccountId);
  }

  async create(userId: string, dto: CreateTransferDto) {
    await this.validate(userId, dto);
    return this.repo.save(this.repo.create({ ...dto, userId }));
  }

  findAll(userId: string, f: TransferFilterDto = {}) {
    assertRange(f.from, f.to, 'from/to');
    const q = this.repo.createQueryBuilder('t').where('t.userId = :userId', { userId });
    if (f.from) q.andWhere('t.date >= :from', { from: f.from });
    if (f.to) q.andWhere('t.date <= :to', { to: f.to });
    if (f.accountId) q.andWhere('(t.fromAccountId = :a OR t.toAccountId = :a)', { a: f.accountId });
    return q.orderBy('t.date', 'DESC').addOrderBy('t.createdAt', 'DESC').addOrderBy('t.id', 'ASC').take(page(f).take).skip(page(f).skip).getMany();
  }

  async update(userId: string, id: string, dto: UpdateTransferDto) {
    // One transaction: the row is locked while it is validated and rewritten, so concurrent edits cannot interleave.
    return this.repo.manager.transaction(async (m) => {
      const t = await m.findOne(Transfer, { where: { id, userId }, lock: { mode: 'pessimistic_write' } });
      if (!t) throw new NotFoundException(`Transfer with ID ${id} not found`);
      Object.assign(t, dto);
      await this.validate(userId, t);
      return m.save(t);
    });
  }

  async remove(userId: string, id: string) {
    const t = await this.repo.findOne({ where: { id, userId } });
    if (!t) throw new NotFoundException(`Transfer with ID ${id} not found`);
    await this.repo.remove(t); // remove (not delete): the sync subscriber writes the tombstone
  }
}
