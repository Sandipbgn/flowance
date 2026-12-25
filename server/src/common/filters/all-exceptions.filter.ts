import { ArgumentsHost, Catch, ExceptionFilter, HttpException, Logger } from '@nestjs/common';
import { STATUS_CODES } from 'http';
import { QueryFailedError } from 'typeorm';

// Postgres error class -> client-safe answer. Anything not listed is a 500.
const PG: Record<string, [number, string]> = {
  '23505': [409, 'Already exists'],
  '23503': [409, 'Conflicts with related data'],
  '23514': [400, 'Value out of allowed range'],
  '23502': [400, 'Missing required value'],
  '22P02': [400, 'Malformed value'],
  '22007': [400, 'Malformed date'],
  '22008': [400, 'Date out of range'],
  '22003': [400, 'Number out of range'],
  '22001': [400, 'Value too long'],
};

/** One error shape for everything: { statusCode, error, message, requestId }. Never exposes stacks, SQL or entities. */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly log = new Logger('Exception');

  catch(ex: any, host: ArgumentsHost) {
    const http = host.switchToHttp();
    const req = http.getRequest();
    const res = http.getResponse();
    let status = 500;
    let message: string | string[] = 'Internal server error';
    let code: string | undefined;

    if (ex instanceof HttpException) {
      status = ex.getStatus();
      const body = ex.getResponse();
      message = typeof body === 'string' ? body : ((body as any).message ?? ex.message);
      if (typeof (body as any)?.code === 'string') code = (body as any).code; // machine-readable code from coded()
    } else if (ex instanceof QueryFailedError) {
      const hit = PG[(ex as any).driverError?.code];
      if (hit) [status, message] = hit;
    } else if (Number.isInteger(ex?.status) && ex.status >= 400 && ex.status < 500) {
      // body-parser errors (bad JSON, payload too large): status is trusted, the text is not echoed
      status = ex.status;
      message = status === 413 ? 'Payload too large' : 'Malformed request';
    }

    const requestId = req?.id;
    if (status >= 500) this.log.error(`${req?.method} ${String(req?.originalUrl).split('?')[0]} rid=${requestId} ${ex?.stack ?? ex}`);
    else if (ex instanceof QueryFailedError) this.log.warn(`rid=${requestId} db ${(ex as any).driverError?.code} ${(ex as any).driverError?.constraint ?? ''}`);

    if (res.headersSent) return;
    res.status(status).json({ statusCode: status, error: STATUS_CODES[status], ...(code && { code }), message, requestId });
  }
}
