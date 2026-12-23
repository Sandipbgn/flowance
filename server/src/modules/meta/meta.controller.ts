import { Controller, Get } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { CURRENCIES } from './currencies';

@ApiTags('Meta')
@Protected()
@Controller('meta')
export class MetaController {
  @Get('currencies')
  currencies() {
    return CURRENCIES;
  }
}
