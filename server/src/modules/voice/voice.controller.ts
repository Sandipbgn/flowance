import {
  Controller,
  Get,
  HttpCode,
  Post,
  Req,
  UseGuards,
  UseInterceptors,
} from '@nestjs/common';
import { ApiConsumes, ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { VoiceOutcomeInterceptor } from './voice.outcome';
import { VoiceRateGuard } from './voice.rate-limit';
import { VoiceService } from './voice.service';
import { VoiceUploadInterceptor } from './voice.upload';

@ApiTags('Voice')
@Protected()
@Controller('voice')
export class VoiceController {
  constructor(private readonly service: VoiceService) {}

  @Get('status')
  status() {
    return this.service.status();
  }

  /**
   * multipart: `audio` (file) + `context` (JSON string). Returns drafts only; nothing is saved.
   * Optional `Idempotency-Key` (UUID) is honoured by an in-memory 2-minute cache inside the service, never the DB idempotency
   * table (that would persist the transcript; see phase6-voice-guards.md).
   */
  @Post('parse')
  @HttpCode(200)
  @ApiConsumes('multipart/form-data')
  @UseGuards(VoiceRateGuard)
  @UseInterceptors(VoiceOutcomeInterceptor, VoiceUploadInterceptor)
  parse(@Req() req) {
    return this.service.parse(req.file, req.body?.context, {
      userId: req.user?.id,
      idempotencyKey: req.headers['idempotency-key'],
      meta: req.voiceMeta,
    });
  }
}
