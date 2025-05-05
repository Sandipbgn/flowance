import { Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository, Between, Like, FindManyOptions } from 'typeorm';
import { Expense, ExpenseCategory } from './entities/expense.entity';
import { Budget } from './entities/budget.entity';
import {
  CreateExpenseDto,
  UpdateExpenseDto,
  ExpenseFilterDto,
} from './dto/expense.dto';
import {
  CreateBudgetDto,
  UpdateBudgetDto,
  BudgetFilterDto,
} from './dto/budget.dto';

@Injectable()
export class ExpensesService {
  constructor(
    @InjectRepository(Expense)
    private readonly expenseRepository: Repository<Expense>,
    @InjectRepository(Budget)
    private readonly budgetRepository: Repository<Budget>,
  ) {}

  /* Expense methods */
  async createExpense(
    userId: string,
    createExpenseDto: CreateExpenseDto,
  ): Promise<Expense> {
    const expense = this.expenseRepository.create({
      ...createExpenseDto,
      userId,
    });

    return this.expenseRepository.save(expense);
  }

  async findAllExpenses(
    userId: string,
    filterDto: ExpenseFilterDto = {},
  ): Promise<Expense[]> {
    const query: FindManyOptions<Expense> = {
      where: { userId },
      order: { date: 'DESC' },
    };

    if (filterDto.category) {
      query.where = {
        ...query.where,
        category: filterDto.category,
      };
    }

    if (filterDto.startDate && filterDto.endDate) {
      query.where = {
        ...query.where,
        date: Between(filterDto.startDate, filterDto.endDate),
      };
    }

    if (filterDto.minAmount && filterDto.maxAmount) {
      query.where = {
        ...query.where,
        amount: Between(filterDto.minAmount, filterDto.maxAmount),
      };
    }

    if (filterDto.searchTerm) {
      query.where = {
        ...query.where,
        description: Like(`%${filterDto.searchTerm}%`),
      };
    }

    return this.expenseRepository.find(query);
  }

  async findExpenseById(userId: string, id: string): Promise<Expense> {
    const expense = await this.expenseRepository.findOne({
      where: { id, userId },
    });

    if (!expense) {
      throw new NotFoundException(`Expense with ID ${id} not found`);
    }

    return expense;
  }

  async updateExpense(
    userId: string,
    id: string,
    updateExpenseDto: UpdateExpenseDto,
  ): Promise<Expense> {
    const expense = await this.findExpenseById(userId, id);

    // Update expense properties
    Object.assign(expense, updateExpenseDto);

    return this.expenseRepository.save(expense);
  }

  async deleteExpense(userId: string, id: string): Promise<void> {
    const result = await this.expenseRepository.delete({ id, userId });

    if (result.affected === 0) {
      throw new NotFoundException(`Expense with ID ${id} not found`);
    }
  }

  /* Budget methods */
  async createBudget(
    userId: string,
    createBudgetDto: CreateBudgetDto,
  ): Promise<Budget> {
    // Check if a budget for this category, month, and year already exists
    const existingBudget = await this.budgetRepository.findOne({
      where: {
        userId,
        category: createBudgetDto.category,
        month: createBudgetDto.month,
        year: createBudgetDto.year,
      },
    });

    if (existingBudget) {
      // Update existing budget
      existingBudget.amount = createBudgetDto.amount;
      return this.budgetRepository.save(existingBudget);
    }

    // Create new budget
    const budget = this.budgetRepository.create({
      ...createBudgetDto,
      userId,
    });

    return this.budgetRepository.save(budget);
  }

  async findAllBudgets(
    userId: string,
    filterDto: BudgetFilterDto = {},
  ): Promise<Budget[]> {
    const query: FindManyOptions<Budget> = {
      where: { userId },
      order: { year: 'DESC', month: 'DESC' },
    };

    if (filterDto.category) {
      query.where = {
        ...query.where,
        category: filterDto.category,
      };
    }

    if (filterDto.month) {
      query.where = {
        ...query.where,
        month: filterDto.month,
      };
    }

    if (filterDto.year) {
      query.where = {
        ...query.where,
        year: filterDto.year,
      };
    }

    return this.budgetRepository.find(query);
  }

  async findBudgetById(userId: string, id: string): Promise<Budget> {
    const budget = await this.budgetRepository.findOne({
      where: { id, userId },
    });

    if (!budget) {
      throw new NotFoundException(`Budget with ID ${id} not found`);
    }

    return budget;
  }

  async updateBudget(
    userId: string,
    id: string,
    updateBudgetDto: UpdateBudgetDto,
  ): Promise<Budget> {
    const budget = await this.findBudgetById(userId, id);

    // Update budget properties
    Object.assign(budget, updateBudgetDto);

    return this.budgetRepository.save(budget);
  }

  async deleteBudget(userId: string, id: string): Promise<void> {
    const result = await this.budgetRepository.delete({ id, userId });

    if (result.affected === 0) {
      throw new NotFoundException(`Budget with ID ${id} not found`);
    }
  }

  /* Analytics methods */
  async getMonthlySpendingSummary(
    userId: string,
    year: number,
    month: number,
  ): Promise<any> {
    // Get all expenses for the specified month
    const startDate = new Date(year, month - 1, 1);
    const endDate = new Date(year, month, 0);

    const expenses = await this.expenseRepository.find({
      where: {
        userId,
        date: Between(startDate, endDate),
      },
    });

    // Get all budgets for the specified month
    const budgets = await this.budgetRepository.find({
      where: {
        userId,
        month,
        year,
      },
    });

    // Calculate spending by category
    const spendingByCategory = {};
    expenses.forEach((expense) => {
      const { category, amount } = expense;
      if (!spendingByCategory[category]) {
        spendingByCategory[category] = 0;
      }
      spendingByCategory[category] += Number(amount);
    });

    // Compare with budgets
    const budgetComparison = {};
    Object.values(ExpenseCategory).forEach((category) => {
      const spent = spendingByCategory[category] || 0;
      const budget = budgets.find((b) => b.category === category);
      const budgetAmount = budget ? Number(budget.amount) : 0;

      budgetComparison[category] = {
        spent,
        budget: budgetAmount,
        remaining: budgetAmount - spent,
        percentage: budgetAmount > 0 ? (spent / budgetAmount) * 100 : 0,
      };
    });

    // Calculate totals
    const totalSpent = Object.values(spendingByCategory).reduce(
      (sum: number, amount: number) => sum + amount,
       0
    ) as number;

    const totalBudget = budgets.reduce(
      (sum, budget) => sum + Number(budget.amount),
      0
    );

    return {
      totalSpent,
      totalBudget,
      remaining: totalBudget - totalSpent,
      percentage: totalBudget > 0 ? (totalSpent / totalBudget) * 100 : 0,
      byCategory: budgetComparison,
    };
  }
}
