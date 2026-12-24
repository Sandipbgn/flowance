import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { AttachmentsController } from './attachments.controller';
import { AttachmentCascade, AttachmentsMaintenance } from './attachments.maintenance';
import { AttachmentsService } from './attachments.service';
import { Attachment } from './entities/attachment.entity';

@Module({
  imports: [TypeOrmModule.forFeature([Attachment])],
  controllers: [AttachmentsController],
  providers: [AttachmentsService, AttachmentCascade, AttachmentsMaintenance],
  exports: [AttachmentsService, AttachmentsMaintenance],
})
export class AttachmentsModule {}
