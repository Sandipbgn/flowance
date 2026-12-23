import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Query, Request } from '@nestjs/common';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { TransfersService } from './transfers.service';
import { CreateTransferDto, TransferFilterDto, UpdateTransferDto } from './dto/transfer.dto';

@ApiTags('Transfers')
@Protected()
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('transfers')
export class TransfersController {
  constructor(private readonly service: TransfersService) {}

  @Get()
  findAll(@Request() req, @Query() f: TransferFilterDto) {
    return this.service.findAll(req.user.id, f);
  }

  @Post()
  @Idempotent()
  create(@Request() req, @Body() dto: CreateTransferDto) {
    return this.service.create(req.user.id, dto);
  }

  @Put(':id')
  update(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateTransferDto) {
    return this.service.update(req.user.id, id, dto);
  }

  @Delete(':id')
  @HttpCode(204)
  remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.remove(req.user.id, id);
  }
}
