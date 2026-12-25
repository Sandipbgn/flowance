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
   * No Idempotency-Key: replaying would mean storing the transcript in the idempotency table (see phase5-voice-server.md).
   */
  @Post('parse')
  @HttpCode(200)
  @ApiConsumes('multipart/form-data')
  @UseGuards(VoiceRateGuard)
  @UseInterceptors(VoiceUploadInterceptor)
  parse(@Req() req) {
    return this.service.parse(req.file, req.body?.context);
  }
}
