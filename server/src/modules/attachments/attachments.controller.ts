import { Controller, Delete, Get, Headers, HttpCode, NotFoundException, Param, ParseUUIDPipe, PayloadTooLargeException, Post, Req, Request, Res, StreamableFile } from '@nestjs/common';
import { ApiNotFoundResponse, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import type { Request as Req_, Response } from 'express';
import { Protected } from '../../common/protected.decorator';
import { store } from './attachment-file';
import { AttachmentsService } from './attachments.service';
import { MAX_BYTES } from './dto/attachment.dto';

// Own per-user bucket; THROTTLE_LIMIT overrides (tests).
const LIMIT = Number(process.env.THROTTLE_LIMIT) || (process.env.NODE_ENV === 'test' ? 100000 : 120);

/** Raw body with a hard cap: Content-Length is checked up front, and the stream is cut the moment it exceeds the cap. */
function readBody(req: Req_, max: number): Promise<Buffer> {
  const declared = Number(req.headers['content-length']);
  if (declared > max) return Promise.reject(new PayloadTooLargeException(`Max ${max} bytes`));
  return new Promise((resolve, reject) => {
    const parts: Buffer[] = [];
    let n = 0;
    req.on('data', (c: Buffer) => {
      n += c.length;
      if (n > max) {
        parts.length = 0;
        req.removeAllListeners('data');
        req.resume();
        reject(new PayloadTooLargeException(`Max ${max} bytes`));
      } else parts.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(parts)));
    req.on('error', reject);
  });
}

@ApiTags('Attachments')
@Protected()
@Throttle({ default: { limit: LIMIT, ttl: 60_000 } })
@ApiNotFoundResponse({ description: 'Not found, or owned by another user' })
@Controller('attachments')
export class AttachmentsController {
  constructor(private readonly service: AttachmentsService) {}

  /** Raw image bytes as the body. The metadata must exist first (created through /sync/push). */
  @Post(':id')
  async upload(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Req() raw: Req_, @Res({ passthrough: true }) res: Response, @Headers('x-content-sha256') sha?: string) {
    const meta = await this.service.findOne(req.user.id, id); // 404 before reading any bytes
    const data = await readBody(raw, Math.min(meta.size, MAX_BYTES));
    const { row, created } = await this.service.upload(req.user.id, id, data, sha);
    res.status(created ? 201 : 200);
    return row;
  }

  @Get(':id/file')
  async file(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Res({ passthrough: true }) res: Response) {
    const row = await this.service.findOne(req.user.id, id);
    if (!row.uploaded || !(await store.exists(req.user.id, row.storedName))) throw new NotFoundException('File not available');
    res.set({
      'Content-Type': row.mime,
      'Content-Length': String(row.size),
      'X-Content-Type-Options': 'nosniff',
      'Cache-Control': 'private, no-store',
      'Content-Disposition': 'inline; filename="attachment"',
    });
    return new StreamableFile(store.stream(req.user.id, row.storedName));
  }

  @Delete(':id')
  @HttpCode(204)
  async remove(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    const row = await this.service.findOne(req.user.id, id);
    await this.service.remove(req.user.id, id);
    await store.remove(req.user.id, row.storedName);
  }
}
