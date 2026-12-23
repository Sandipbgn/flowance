import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Request } from '@nestjs/common';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { ApiConflictResponse, ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { AccountsService } from './accounts.service';
import { CreateAccountDto, UpdateAccountDto } from './dto/account.dto';

@ApiTags('Accounts')
@Protected()
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('accounts')
export class AccountsController {
  constructor(private readonly service: AccountsService) {}

  @Get()
  list(@Request() req) {
    return this.service.list(req.user.id);
  }

  @Post()
  @Idempotent()
  @ApiConflictResponse({ description: 'Name already used by another of your accounts' })
  create(@Request() req, @Body() dto: CreateAccountDto) {
    return this.service.create(req.user.id, dto);
  }

  @Put(':id')
  update(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateAccountDto) {
    return this.service.update(req.user.id, id, dto);
  }

  @Delete(':id')
  @HttpCode(204)
  @ApiConflictResponse({ description: 'Account has history; archive it instead' })
  remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.remove(req.user.id, id);
  }
}
