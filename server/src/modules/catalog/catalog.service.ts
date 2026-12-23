import { BadRequestException, ConflictException, Injectable, NotFoundException, OnModuleInit } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { IsNull, Repository } from 'typeorm';
import { coded } from '../../common/coded-exception';
import { Category, CategoryType } from './entities/category.entity';
import { PaymentMethod } from './entities/payment-method.entity';
import { CreateCategoryDto, CreatePaymentMethodDto } from './dto/catalog.dto';

// Expense names match the old ExpenseCategory enum so existing clients keep working.
const DEFAULT_CATEGORIES: Record<CategoryType, string[]> = {
  expense: ['housing', 'transportation', 'food', 'utilities', 'insurance', 'healthcare',
    'personal', 'entertainment', 'education', 'savings', 'debt', 'other'],
  income: ['salary', 'business', 'freelance', 'investment', 'gift', 'other'],
};
const MAX_CATEGORIES = 200, MAX_METHODS = 50;
const DEFAULT_METHODS = ['cash', 'card', 'bank transfer', 'mobile wallet'];

@Injectable()
export class CatalogService implements OnModuleInit {
  constructor(
    @InjectRepository(Category) private readonly categories: Repository<Category>,
    @InjectRepository(PaymentMethod) private readonly methods: Repository<PaymentMethod>,
  ) {}

  async onModuleInit() {
    if (!(await this.categories.countBy({ userId: IsNull() }))) {
      await this.categories.save(
        (Object.keys(DEFAULT_CATEGORIES) as CategoryType[]).flatMap((type) =>
          DEFAULT_CATEGORIES[type].map((name) => this.categories.create({ name, type, userId: null })),
        ),
      );
    }
    if (!(await this.methods.countBy({ userId: IsNull() }))) {
      await this.methods.save(DEFAULT_METHODS.map((name) => this.methods.create({ name, userId: null })));
    }
  }

  listCategories(userId: string, type?: CategoryType) {
    const t = type ? { type } : {};
    return this.categories.find({
      where: [{ userId: IsNull(), ...t }, { userId, ...t }],
      order: { type: 'ASC', name: 'ASC' },
    });
  }

  async createCategory(userId: string, dto: CreateCategoryDto & { id?: string }) {
    const name = dto.name.trim().toLowerCase();
    if ((await this.categories.countBy({ userId })) >= MAX_CATEGORIES) throw coded(BadRequestException, 'LIMIT_REACHED', `At most ${MAX_CATEGORIES} custom categories`);
    const dup = await this.categories.findOne({
      where: [{ userId: IsNull(), name, type: dto.type }, { userId, name, type: dto.type }],
    });
    if (dup) throw coded(ConflictException, 'NAME_TAKEN', 'Category already exists');
    return this.categories.save(this.categories.create({ id: dto.id, name, type: dto.type, userId }));
  }

  async deleteCategory(userId: string, id: string) {
    const c = await this.categories.findOne({ where: { id, userId } }); // defaults have userId null, never match
    if (!c) throw new NotFoundException('Category not found (default categories cannot be deleted)');
    await this.categories.remove(c); // remove (not delete): the sync subscriber writes the tombstone
  }

  /** Throws 400 unless `name` is a default or the user's own category of that type. */
  async assertCategory(userId: string, type: CategoryType, name: string) {
    const ok = await this.categories.exists({
      where: [{ userId: IsNull(), name, type }, { userId, name, type }],
    });
    if (!ok) throw new BadRequestException(`Unknown ${type} category "${name}"`);
  }

  listMethods(userId: string) {
    return this.methods.find({ where: [{ userId: IsNull() }, { userId }], order: { name: 'ASC' } });
  }

  async createMethod(userId: string, dto: CreatePaymentMethodDto & { id?: string }) {
    const name = dto.name.trim().toLowerCase();
    if ((await this.methods.countBy({ userId })) >= MAX_METHODS) throw coded(BadRequestException, 'LIMIT_REACHED', `At most ${MAX_METHODS} custom payment methods`);
    if (await this.methods.exists({ where: [{ userId: IsNull(), name }, { userId, name }] })) {
      throw coded(ConflictException, 'NAME_TAKEN', 'Payment method already exists');
    }
    return this.methods.save(this.methods.create({ id: dto.id, name, userId }));
  }

  async deleteMethod(userId: string, id: string) {
    const m = await this.methods.findOne({ where: { id, userId } });
    if (!m) throw new NotFoundException('Payment method not found (defaults cannot be deleted)');
    await this.methods.remove(m); // remove (not delete): the sync subscriber writes the tombstone
  }

  async assertMethod(userId: string, name?: string) {
    if (!name) return;
    const ok = await this.methods.exists({ where: [{ userId: IsNull(), name }, { userId, name }] });
    if (!ok) throw new BadRequestException(`Unknown payment method "${name}"`);
  }
}
