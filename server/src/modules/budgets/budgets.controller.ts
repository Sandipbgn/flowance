import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Query, Request } from '@nestjs/common';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { BudgetsService } from './budgets.service';
import { BudgetFilterDto, CreateBudgetDto, UpdateBudgetDto } from './dto/budget.dto';

@ApiTags('Budgets')
@Protected()
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('budgets')
export class BudgetsController {
  constructor(private readonly service: BudgetsService) {}

  @Post()
  @Idempotent()
  create(@Request() req, @Body() dto: CreateBudgetDto) {
    return this.service.create(req.user.id, dto);
  }

  @Get()
  findAll(@Request() req, @Query() filter: BudgetFilterDto) {
    return this.service.findAll(req.user.id, filter);
  }

  @Get(':id')
  findOne(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.findOne(req.user.id, id);
  }

  @Put(':id')
  update(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateBudgetDto) {
    return this.service.update(req.user.id, id, dto);
  }

  @Delete(':id')
  @HttpCode(204)
  remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.remove(req.user.id, id);
  }
}
