import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Patch, Post, Query, Request } from '@nestjs/common';
import { Idempotent } from '../../common/idempotency/idempotent.decorator';
import { ApiTags } from '@nestjs/swagger';
import { Protected } from '../../common/protected.decorator';
import { CatalogService } from './catalog.service';
import { CategoryQueryDto, CreateCategoryDto, CreatePaymentMethodDto, UpdateCategoryDto } from './dto/catalog.dto';

@ApiTags('Categories & payment methods')
@Protected()
@Controller()
export class CatalogController {
  constructor(private readonly catalog: CatalogService) {}

  @Get('categories')
  categories(@Request() req, @Query() q: CategoryQueryDto) {
    return this.catalog.listCategories(req.user.id, q.type);
  }

  @Post('categories')
  @Idempotent()
  createCategory(@Request() req, @Body() dto: CreateCategoryDto) {
    return this.catalog.createCategory(req.user.id, dto);
  }

  @Patch('categories/:id')
  updateCategory(@Request() req, @Param('id', ParseUUIDPipe) id: string, @Body() dto: UpdateCategoryDto) {
    return this.catalog.updateCategory(req.user.id, id, dto);
  }

  @Delete('categories/:id')
  @HttpCode(204)
  deleteCategory(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.catalog.deleteCategory(req.user.id, id);
  }

  @Get('payment-methods')
  methods(@Request() req) {
    return this.catalog.listMethods(req.user.id);
  }

  @Post('payment-methods')
  @Idempotent()
  createMethod(@Request() req, @Body() dto: CreatePaymentMethodDto) {
    return this.catalog.createMethod(req.user.id, dto);
  }

  @Delete('payment-methods/:id')
  @HttpCode(204)
  deleteMethod(@Request() req, @Param('id', ParseUUIDPipe) id: string) {
    return this.catalog.deleteMethod(req.user.id, id);
  }
}
