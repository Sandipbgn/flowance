import { Module } from '@nestjs/common';
import { environment } from '../../config/environment.config';
import { GeminiVoiceParser } from './voice.parser';
import { VoiceController } from './voice.controller';
import { VoiceGate, VoiceIdempotency, VoiceMetrics } from './voice.gate';
import { VoiceOutcomeInterceptor } from './voice.outcome';
import { VoiceRateGuard } from './voice.rate-limit';
import { VoiceService } from './voice.service';
import { VoiceUploadInterceptor } from './voice.upload';
import { VOICE_PARSER, VoiceParser } from './voice.types';

const disabled: VoiceParser = {
  enabled: false,
  parse: () => Promise.reject(new Error('voice disabled')),
};

@Module({
  controllers: [VoiceController],
  providers: [
    VoiceService,
    VoiceRateGuard,
    VoiceUploadInterceptor,
    VoiceOutcomeInterceptor,
    VoiceGate,
    VoiceIdempotency,
    VoiceMetrics,
    // Selected by DI token so tests (and a future provider) swap it. No key = feature off.
    {
      provide: VOICE_PARSER,
      useFactory: (): VoiceParser =>
        environment.voice.geminiApiKey
          ? new GeminiVoiceParser(
              environment.voice.geminiApiKey,
              environment.voice.model,
            )
          : disabled,
    },
  ],
})
export class VoiceModule {}
