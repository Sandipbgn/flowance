import {
  Controller,
  Get,
  Post,
  Put,
  Delete,
  Body,
  Param,
  Query,
  UseGuards,
  Request,
  ValidationPipe,
} from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { ExpensesService } from './expenses.service';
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
import { Expense } from './entities/expense.entity';
import { Budget } from './entities/budget.entity';

@Controller('expenses')
@UseGuards(JwtAuthGuard)
export class ExpensesController {
  constructor(private readonly expensesService: ExpensesService) {}

  /* Expense endpoints */
  @Post()
  createExpense(
    @Request() req,
    @Body(ValidationPipe) createExpenseDto: CreateExpenseDto,
  ): Promise<Expense> {
    return this.expensesService.createExpense(req.user.id, createExpenseDto);
  }

  @Get()
  findAllExpenses(
    @Request() req,
    @Query() filterDto: ExpenseFilterDto,
  ): Promise<Expense[]> {
    return this.expensesService.findAllExpenses(req.user.id, filterDto);
  }

  @Get(':id')
  findExpenseById(@Request() req, @Param('id') id: string): Promise<Expense> {
    return this.expensesService.findExpenseById(req.user.id, id);
  }

  @Put(':id')
  updateExpense(
    @Request() req,
    @Param('id') id: string,
    @Body(ValidationPipe) updateExpenseDto: UpdateExpenseDto,
  ): Promise<Expense> {
    return this.expensesService.updateExpense(
      req.user.id,
      id,
      updateExpenseDto,
    );
  }

  @Delete(':id')
  deleteExpense(@Request() req, @Param('id') id: string): Promise<void> {
    return this.expensesService.deleteExpense(req.user.id, id);
  }

  /* Budget endpoints */
  @Post('budgets')
  createBudget(
    @Request() req,
    @Body(ValidationPipe) createBudgetDto: CreateBudgetDto,
  ): Promise<Budget> {
    return this.expensesService.createBudget(req.user.id, createBudgetDto);
  }

  @Get('budgets')
  findAllBudgets(
    @Request() req,
    @Query() filterDto: BudgetFilterDto,
  ): Promise<Budget[]> {
    return this.expensesService.findAllBudgets(req.user.id, filterDto);
  }

  @Get('budgets/:id')
  findBudgetById(@Request() req, @Param('id') id: string): Promise<Budget> {
    return this.expensesService.findBudgetById(req.user.id, id);
  }

  @Put('budgets/:id')
  updateBudget(
    @Request() req,
    @Param('id') id: string,
    @Body(ValidationPipe) updateBudgetDto: UpdateBudgetDto,
  ): Promise<Budget> {
    return this.expensesService.updateBudget(req.user.id, id, updateBudgetDto);
  }

  @Delete('budgets/:id')
  deleteBudget(@Request() req, @Param('id') id: string): Promise<void> {
    return this.expensesService.deleteBudget(req.user.id, id);
  }

  /* Analytics endpoints */
  @Get('analytics/monthly-summary')
  getMonthlySpendingSummary(
    @Request() req,
    @Query('year') year: number,
    @Query('month') month: number,
  ): Promise<any> {
    return this.expensesService.getMonthlySpendingSummary(
      req.user.id,
      year,
      month,
    );
  }
}
