import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { IncomeController } from './income.controller';
import { IncomeService } from './income.service';
import { Income } from './entities/income.entity';
import { AccountsModule } from '../accounts/accounts.module';
import { CatalogModule } from '../catalog/catalog.module';

@Module({
  imports: [TypeOrmModule.forFeature([Income]), CatalogModule, AccountsModule],
  controllers: [IncomeController],
  providers: [IncomeService],
})
export class IncomeModule {}
