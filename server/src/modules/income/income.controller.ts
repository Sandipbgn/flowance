import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Query, Request } from '@nestjs/common';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { Income } from './entities/income.entity';
import { IncomeService } from './income.service';
import { CreateIncomeDto, IncomeFilterDto, UpdateIncomeDto } from './dto/income.dto';

@ApiTags('Incomes')
@Protected()
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('income')
export class IncomeController {
  constructor(private readonly service: IncomeService) {}

  @Post()
  @Idempotent()
  create(@Request() req, @Body() dto: CreateIncomeDto): Promise<Income> {
    return this.service.create(req.user.id, dto);
  }

  @Get()
  findAll(@Request() req, @Query() filter: IncomeFilterDto): Promise<Income[]> {
    return this.service.findAll(req.user.id, filter);
  }

  @Get(':id')
  findOne(@Request() req, @Param('id', ParseUUIDPipe) id: string): Promise<Income> {
    return this.service.findOne(req.user.id, id);
  }

  @Put(':id')
  update(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateIncomeDto): Promise<Income> {
    return this.service.update(req.user.id, id, dto);
  }

  @Delete(':id')
  @HttpCode(204)
  remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.remove(req.user.id, id);
  }
}
