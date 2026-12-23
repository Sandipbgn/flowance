import { Body, Controller, Get, HttpCode, Post, Query, Request } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { Protected } from '../../common/protected.decorator';
import { PullQueryDto, PushDto, MAX_PULL } from './sync.dto';
import { SyncService } from './sync.service';

// Per user (UserThrottlerGuard keys by verified token), sized for batches; THROTTLE_LIMIT overrides (tests).
const LIMIT = Number(process.env.THROTTLE_LIMIT) || (process.env.NODE_ENV === 'test' ? 100000 : 60);

@ApiTags('Sync')
@Protected()
@Throttle({ default: { limit: LIMIT, ttl: 60_000 } })
@Controller('sync')
export class SyncController {
  constructor(private readonly sync: SyncService) {}

  @Get('pull')
  pull(@Request() req, @Query() q: PullQueryDto) {
    return this.sync.pull(req.user.id, q.since ?? 0, q.limit ?? MAX_PULL);
  }

  @Post('push')
  @HttpCode(200)
  push(@Request() req, @Body() body: PushDto) {
    return this.sync.push(req.user.id, body.ops);
  }
}
