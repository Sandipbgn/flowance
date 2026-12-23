import { HttpException } from '@nestjs/common';

/** An HttpException that also carries a machine-readable `code` (read by /sync/push; REST clients still see `message`). */
export const coded = (Ex: new (body: object) => HttpException, code: string, message: string) => new Ex({ message, code });
