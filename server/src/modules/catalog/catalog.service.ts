import { BadRequestException, ConflictException, Injectable, NotFoundException, OnModuleInit } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { IsNull, Not, Repository } from 'typeorm';
import { coded } from '../../common/coded-exception';
import { Category, CategoryType } from './entities/category.entity';
import { PaymentMethod } from './entities/payment-method.entity';
import { CreateCategoryDto, CreatePaymentMethodDto, UpdateCategoryDto } from './dto/catalog.dto';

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

  /** Defaults plus the user's own. A user row of the same name+type replaces (shadows) the default; ordered by the user's sortOrder. */
  async listCategories(userId: string, type?: CategoryType) {
    const t = type ? { type } : {};
    const rows = await this.categories.find({ where: [{ userId: IsNull(), ...t }, { userId, ...t }] });
    const mine = new Set(rows.filter((c) => c.userId).map((c) => `${c.type}/${c.name}`));
    return rows
      .filter((c) => c.userId || !mine.has(`${c.type}/${c.name}`))
      .sort((a, b) => a.type.localeCompare(b.type) || a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));
  }

  async createCategory(userId: string, dto: CreateCategoryDto & { id?: string }) {
    const name = dto.name.trim().toLowerCase();
    if ((await this.categories.countBy({ userId })) >= MAX_CATEGORIES) throw coded(BadRequestException, 'LIMIT_REACHED', `At most ${MAX_CATEGORIES} custom categories`);
    // Only the user's own rows clash: a row of the same name as a default shadows it (that is how a default gets reordered/hidden).
    if (await this.categories.exists({ where: { userId, name, type: dto.type } })) throw coded(ConflictException, 'NAME_TAKEN', 'Category already exists');
    return this.categories.save(this.categories.create({ id: dto.id, name, type: dto.type, userId, sortOrder: dto.sortOrder ?? 0 }));
  }

  /** Rename and/or reorder. A name used by any transaction or budget is locked (they reference categories by name). */
  async updateCategory(userId: string, id: string, dto: UpdateCategoryDto) {
    const c = await this.categories.findOne({ where: { id, userId } });
    if (!c) throw new NotFoundException('Category not found (default categories cannot be edited)');
    if (dto.type && dto.type !== c.type) throw coded(BadRequestException, 'VALIDATION', 'A category cannot change type');
    const name = dto.name?.trim().toLowerCase();
    if (name && name !== c.name) {
      if (await this.categories.exists({ where: { userId, name, type: c.type, id: Not(id) } })) throw coded(ConflictException, 'NAME_TAKEN', 'Category already exists');
      const [{ used }] = await this.categories.query(
        `SELECT (EXISTS (SELECT 1 FROM expenses WHERE "userId" = $1 AND category = $2)
              OR EXISTS (SELECT 1 FROM incomes WHERE "userId" = $1 AND category = $2)
              OR EXISTS (SELECT 1 FROM budgets WHERE "userId" = $1 AND category = $2)) AS used`,
        [userId, c.name],
      );
      if (used) throw coded(ConflictException, 'CATEGORY_IN_USE', 'Transactions or budgets use this category, so it cannot be renamed');
      c.name = name;
    }
    if (dto.sortOrder !== undefined) c.sortOrder = dto.sortOrder;
    return this.categories.save(c);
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
    const ok = (await this.methods.exists({ where: [{ userId: IsNull(), name }, { userId, name }] })) ||
      // the app derives the method from the chosen account's name
      (await this.methods.query(`SELECT 1 FROM accounts WHERE "userId" = $1 AND lower(name) = lower($2) LIMIT 1`, [userId, name])).length > 0;
    if (!ok) throw new BadRequestException(`Unknown payment method "${name}"`);
  }
}
