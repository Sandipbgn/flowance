import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { Transfer } from './entities/transfer.entity';
import { CreateTransferDto, TransferFilterDto, UpdateTransferDto } from './dto/transfer.dto';
import { AccountsService } from '../accounts/accounts.service';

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
    const q = this.repo.createQueryBuilder('t').where('t.userId = :userId', { userId });
    if (f.from) q.andWhere('t.date >= :from', { from: f.from });
    if (f.to) q.andWhere('t.date <= :to', { to: f.to });
    if (f.accountId) q.andWhere('(t.fromAccountId = :a OR t.toAccountId = :a)', { a: f.accountId });
    return q.orderBy('t.date', 'DESC').addOrderBy('t.createdAt', 'DESC').getMany();
  }

  private async findOne(userId: string, id: string) {
    const t = await this.repo.findOne({ where: { id, userId } });
    if (!t) throw new NotFoundException(`Transfer with ID ${id} not found`);
    return t;
  }

  async update(userId: string, id: string, dto: UpdateTransferDto) {
    const t = await this.findOne(userId, id);
    Object.assign(t, dto);
    await this.validate(userId, t);
    return this.repo.save(t);
  }

  async remove(userId: string, id: string) {
    const r = await this.repo.delete({ id, userId });
    if (!r.affected) throw new NotFoundException(`Transfer with ID ${id} not found`);
  }
}
