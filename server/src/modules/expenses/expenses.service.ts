import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { Expense } from './entities/expense.entity';
import { CreateExpenseDto, ExpenseFilterDto, UpdateExpenseDto } from './dto/expense.dto';
import { AccountsService } from '../accounts/accounts.service';
import { CatalogService } from '../catalog/catalog.service';
import { page } from '../../common/dto/pagination.dto';
import { transactionWhere } from '../../common/transaction-filter';

@Injectable()
export class ExpensesService {
  constructor(
    @InjectRepository(Expense) private readonly repo: Repository<Expense>,
    private readonly catalog: CatalogService,
    private readonly accounts: AccountsService,
  ) {}

  private async validate(userId: string, dto: UpdateExpenseDto) {
    if (dto.category) await this.catalog.assertCategory(userId, 'expense', dto.category);
    await this.catalog.assertMethod(userId, dto.paymentMethod);
    await this.accounts.assertOwned(userId, dto.accountId);
  }

  async create(userId: string, dto: CreateExpenseDto) {
    await this.validate(userId, dto);
    if (dto.id) {
      const existing = await this.repo.findOneBy({ id: dto.id });
      if (existing && existing.userId !== userId) throw new ConflictException('ID already in use');
      if (existing) return this.repo.save(Object.assign(existing, dto));
    }
    return this.repo.save(this.repo.create({ ...dto, userId }));
  }

  findAll(userId: string, f: ExpenseFilterDto = {}) {
    return this.repo.find({
      where: transactionWhere<Expense>(userId, f, f.paymentMethod ? { paymentMethod: f.paymentMethod } : {}),
      order: { date: 'DESC', createdAt: 'DESC', id: 'ASC' },
      ...page(f),
    });
  }

  async findOne(userId: string, id: string) {
    const e = await this.repo.findOne({ where: { id, userId } });
    if (!e) throw new NotFoundException(`Expense with ID ${id} not found`);
    return e;
  }

  async update(userId: string, id: string, dto: UpdateExpenseDto) {
    const e = await this.findOne(userId, id);
    await this.validate(userId, dto);
    return this.repo.save(Object.assign(e, dto));
  }

  async remove(userId: string, id: string) {
    const r = await this.repo.delete({ id, userId });
    if (!r.affected) throw new NotFoundException(`Expense with ID ${id} not found`);
  }
}
