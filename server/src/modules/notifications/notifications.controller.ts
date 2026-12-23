import { Controller, Get, HttpCode, Param, ParseUUIDPipe, Put, Query, Request } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import { IsBoolean, IsOptional } from 'class-validator';
import { PaginationDto } from '../../common/dto/pagination.dto';
import { Protected } from '../../common/protected.decorator';
import { NotificationsService } from './notifications.service';

class NotificationQueryDto extends PaginationDto {
  @IsOptional() @Transform(({ value }) => (value === 'true' ? true : value === 'false' ? false : value)) @IsBoolean() unread?: boolean;
}

@ApiTags('Notifications')
@Protected()
@Controller('notifications')
export class NotificationsController {
  constructor(private readonly service: NotificationsService) {}

  @Get()
  list(@Request() req, @Query() q: NotificationQueryDto) {
    return this.service.list(req.user.id, q.unread, q);
  }

  @Put('read-all')
  @HttpCode(204)
  readAll(@Request() req) {
    return this.service.markAllRead(req.user.id);
  }

  @Put(':id/read')
  read(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.service.markRead(req.user.id, id);
  }
}
