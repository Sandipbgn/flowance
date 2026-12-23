import { Injectable } from '@nestjs/common';

@Injectable()
export class AppService {
  /** Liveness only: no version, no dependency status. */
  health() {
    return { status: 'ok' };
  }
}
