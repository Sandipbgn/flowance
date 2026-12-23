import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Request } from '@nestjs/common';
import { ApiConflictResponse, ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { Protected } from '../../common/protected.decorator';
import { CreateGoalDto, UpdateGoalDto } from './dto/goal.dto';
import { GoalsService } from './goals.service';

@ApiTags('Goals')
@Protected()
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('goals')
export class GoalsController {
  constructor(private readonly service: GoalsService) {}

  @Get()
  list(@Request() req) {
    return this.service.list(req.user.id);
  }

  @Get(':id')
  one(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.findOne(req.user.id, id);
  }

  @Post()
  @Idempotent()
  @ApiConflictResponse({ description: 'Name already used by another of your goals' })
  create(@Request() req, @Body() dto: CreateGoalDto) {
    return this.service.create(req.user.id, dto);
  }

  @Put(':id')
  update(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateGoalDto) {
    return this.service.update(req.user.id, id, dto);
  }

  @Delete(':id')
  @HttpCode(204)
  remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.remove(req.user.id, id);
  }
}
