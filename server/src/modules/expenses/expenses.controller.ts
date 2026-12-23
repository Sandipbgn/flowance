import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Query, Request } from '@nestjs/common';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { Expense } from './entities/expense.entity';
import { ExpensesService } from './expenses.service';
import { CreateExpenseDto, ExpenseFilterDto, UpdateExpenseDto } from './dto/expense.dto';

@ApiTags('Expenses')
@Protected()
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('expenses')
export class ExpensesController {
  constructor(private readonly service: ExpensesService) {}

  @Post()
  @Idempotent()
  create(@Request() req, @Body() dto: CreateExpenseDto): Promise<Expense> {
    return this.service.create(req.user.id, dto);
  }

  @Get()
  findAll(@Request() req, @Query() filter: ExpenseFilterDto): Promise<Expense[]> {
    return this.service.findAll(req.user.id, filter);
  }

  @Get(':id')
  findOne(@Request() req, @Param('id', ParseUUIDPipe) id: string): Promise<Expense> {
    return this.service.findOne(req.user.id, id);
  }

  @Put(':id')
  update(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateExpenseDto): Promise<Expense> {
    return this.service.update(req.user.id, id, dto);
  }

  @Delete(':id')
  @HttpCode(204)
  remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.remove(req.user.id, id);
  }
}
