import {
  BadRequestException,
  HttpException,
  Inject,
  Injectable,
  Logger,
  ServiceUnavailableException,
} from '@nestjs/common';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { coded } from '../../common/coded-exception';
import { environment } from '../../config/environment.config';
import {
  ALLOWED_MIMES,
  claimMatches,
  durationSeconds,
  normalizeMime,
  PROVIDER_MIME,
  sniff,
} from './voice.audio';
import { VoiceContextDto } from './voice.dto';
import { providerError } from './voice.parser';
import { sanitise } from './voice.resolve';
import { tooLarge } from './voice.upload';
import {
  VOICE_PARSER,
  VoiceContext,
  VoiceParser,
  VoiceResult,
} from './voice.types';

const badAudio = (m: string) =>
  coded(BadRequestException, 'VOICE_BAD_AUDIO', m);

@Injectable()
export class VoiceService {
  private readonly log = new Logger('voice');

  constructor(@Inject(VOICE_PARSER) private readonly parser: VoiceParser) {}

  status() {
    return {
      enabled: this.parser.enabled,
      maxSeconds: environment.voice.maxSeconds,
      maxBytes: environment.voice.maxBytes,
    };
  }

  /** Never log or persist anything passed in here: audio, context, transcript and drafts are the user's private data. */
  async parse(
    file: { buffer: Buffer; mimetype: string } | undefined,
    rawContext: unknown,
  ): Promise<VoiceResult> {
    if (!this.parser.enabled)
      throw coded(
        ServiceUnavailableException,
        'VOICE_DISABLED',
        'Voice transactions are not enabled on this server',
      );
    if (!file?.buffer?.length) throw badAudio('Missing "audio" file');
    const claimed = normalizeMime(file.mimetype);
    if (!ALLOWED_MIMES.includes(claimed))
      throw badAudio('Unsupported audio type');
    const kind = sniff(file.buffer);
    if (!kind || !claimMatches(claimed, kind))
      throw badAudio('The file is not valid audio of the declared type');
    const secs = durationSeconds(file.buffer, kind);
    if (secs !== null && secs > environment.voice.maxSeconds + 2)
      throw tooLarge(
        `Recording is longer than ${environment.voice.maxSeconds} seconds`,
      );
    const context = await this.context(rawContext);
    let raw;
    try {
      raw = await this.parser.parse({
        audio: file.buffer,
        mime: PROVIDER_MIME[kind],
        context,
      });
    } catch (e) {
      if (e instanceof HttpException) throw e;
      this.log.warn(`provider crashed (${(e as Error)?.name ?? 'error'})`); // name only: a message or stack could embed request data
      throw providerError();
    }
    return sanitise(raw, context);
  }

  private async context(raw: unknown): Promise<VoiceContext> {
    let json: unknown;
    try {
      json = typeof raw === 'string' ? JSON.parse(raw) : undefined;
    } catch {
      json = undefined;
    }
    if (!json || typeof json !== 'object' || Array.isArray(json))
      throw coded(
        BadRequestException,
        'VOICE_BAD_CONTEXT',
        'The "context" field must be a JSON object',
      );
    const dto = plainToInstance(VoiceContextDto, json);
    const errors = await validate(dto, {
      whitelist: true,
      forbidNonWhitelisted: true,
      validationError: { target: false, value: false },
    });
    if (errors.length)
      throw coded(
        BadRequestException,
        'VOICE_BAD_CONTEXT',
        `Invalid context: ${errors.map((e) => e.property).join(', ')}`,
      );
    return dto;
  }
}
