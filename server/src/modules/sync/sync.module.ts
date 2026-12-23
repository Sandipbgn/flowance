import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { RevSubscriber } from './rev.subscriber';
import { SyncController } from './sync.controller';
import { SyncOp, SyncTombstone, UserSync } from './sync.entities';
import { SyncMaintenance } from './sync.maintenance';
import { SyncService } from './sync.service';

@Module({
  imports: [TypeOrmModule.forFeature([UserSync, SyncTombstone, SyncOp])],
  controllers: [SyncController],
  providers: [SyncService, RevSubscriber, SyncMaintenance],
  exports: [SyncMaintenance],
})
export class SyncModule {}
