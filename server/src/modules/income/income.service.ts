import { Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { Income } from './entities/income.entity';
import { CreateIncomeDto, IncomeFilterDto, UpdateIncomeDto } from './dto/income.dto';
import { AccountsService } from '../accounts/accounts.service';
import { CatalogService } from '../catalog/catalog.service';
import { page } from '../../common/dto/pagination.dto';
import { transactionWhere } from '../../common/transaction-filter';

@Injectable()
export class IncomeService {
  constructor(
    @InjectRepository(Income) private readonly repo: Repository<Income>,
    private readonly catalog: CatalogService,
    private readonly accounts: AccountsService,
  ) {}

  private async validate(userId: string, dto: UpdateIncomeDto) {
    if (dto.category) await this.catalog.assertCategory(userId, 'income', dto.category);
    await this.catalog.assertMethod(userId, dto.receivingMethod);
    await this.accounts.assertOwned(userId, dto.accountId);
  }

  async create(userId: string, dto: CreateIncomeDto) {
    await this.validate(userId, dto);
    return this.repo.save(this.repo.create({ ...dto, userId }));
  }

  findAll(userId: string, f: IncomeFilterDto = {}) {
    return this.repo.find({
      where: transactionWhere<Income>(userId, f, f.receivingMethod ? { receivingMethod: f.receivingMethod } : {}),
      order: { date: 'DESC', createdAt: 'DESC', id: 'ASC' },
      ...page(f),
    });
  }

  async findOne(userId: string, id: string) {
    const e = await this.repo.findOne({ where: { id, userId } });
    if (!e) throw new NotFoundException(`Income with ID ${id} not found`);
    return e;
  }

  async update(userId: string, id: string, dto: UpdateIncomeDto) {
    const e = await this.findOne(userId, id);
    await this.validate(userId, dto);
    return this.repo.save(Object.assign(e, dto));
  }

  async remove(userId: string, id: string) {
    const r = await this.repo.delete({ id, userId });
    if (!r.affected) throw new NotFoundException(`Income with ID ${id} not found`);
  }
}
