import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { CatalogController } from './catalog.controller';
import { CatalogService } from './catalog.service';
import { SchemaGuard } from '../../common/db/schema-guard.service';
import { Category } from './entities/category.entity';
import { PaymentMethod } from './entities/payment-method.entity';

@Module({
  imports: [TypeOrmModule.forFeature([Category, PaymentMethod])],
  controllers: [CatalogController],
  providers: [CatalogService, SchemaGuard],
  exports: [CatalogService],
})
export class CatalogModule {}
