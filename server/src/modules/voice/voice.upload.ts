import {
  BadRequestException,
  CallHandler,
  ExecutionContext,
  Injectable,
  NestInterceptor,
  PayloadTooLargeException,
} from '@nestjs/common';
import * as multer from 'multer';
import { from, mergeMap, Observable } from 'rxjs';
import { coded } from '../../common/coded-exception';
import { environment } from '../../config/environment.config';

const badAudio = (msg: string) =>
  coded(BadRequestException, 'VOICE_BAD_AUDIO', msg);
export const tooLarge = (msg: string) =>
  coded(PayloadTooLargeException, 'VOICE_TOO_LARGE', msg);

/**
 * multipart/form-data -> req.file (`audio`, memory only, never on disk) + req.body.context (string).
 * Own multer wrapper instead of FileInterceptor so every failure carries a contract error code.
 */
@Injectable()
export class VoiceUploadInterceptor implements NestInterceptor {
  private readonly upload = multer({
    storage: multer.memoryStorage(),
    limits: {
      fileSize: environment.voice.maxBytes,
      files: 1,
      fields: 1,
      fieldSize: 64 * 1024,
      parts: 3,
      fieldNameSize: 50,
    },
  }).single('audio');

  intercept(ctx: ExecutionContext, next: CallHandler): Observable<unknown> {
    const req = ctx.switchToHttp().getRequest();
    const res = ctx.switchToHttp().getResponse();
    if (!req.is('multipart/form-data'))
      throw badAudio(
        'Send multipart/form-data with an "audio" file and a "context" field',
      );
    const declared = Number(req.headers['content-length']);
    if (declared > environment.voice.maxBytes + 128 * 1024)
      throw tooLarge('Recording is too large'); // before reading a byte
    const run = new Promise<void>((resolve, reject) =>
      this.upload(req, res, (err: any) => {
        if (!err) return resolve();
        if (err.code === 'LIMIT_FILE_SIZE')
          return reject(tooLarge('Recording is too large'));
        reject(badAudio('Malformed upload')); // other multer errors: never echo their text
      }),
    );
    return from(run).pipe(mergeMap(() => next.handle()));
  }
}
