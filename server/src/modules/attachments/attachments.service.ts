import { ConflictException, Injectable, NotFoundException, UnprocessableEntityException, UnsupportedMediaTypeException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { createHash, randomUUID } from 'crypto';
import { Repository } from 'typeorm';
import { coded } from '../../common/coded-exception';
import { Expense } from '../expenses/entities/expense.entity';
import { Income } from '../income/entities/income.entity';
import { sniffMime, store } from './attachment-file';
import { CreateAttachmentDto, MAX_PER_OWNER } from './dto/attachment.dto';
import { Attachment } from './entities/attachment.entity';

@Injectable()
export class AttachmentsService {
  constructor(@InjectRepository(Attachment) private readonly repo: Repository<Attachment>) {}

  /** Metadata create (via sync push). The owner must be the caller's own expense/income; max 5 per owner. */
  async create(userId: string, dto: CreateAttachmentDto & { id: string }) {
    const owner = dto.ownerType === 'expense' ? Expense : Income;
    if (!(await this.repo.manager.getRepository(owner).existsBy({ id: dto.ownerId, userId }))) {
      throw coded(UnprocessableEntityException, 'UNKNOWN_OWNER', 'The transaction does not exist');
    }
    if ((await this.repo.countBy({ userId, ownerId: dto.ownerId })) >= MAX_PER_OWNER) {
      throw coded(ConflictException, 'LIMIT_REACHED', `At most ${MAX_PER_OWNER} attachments per transaction`);
    }
    return this.repo.save(this.repo.create({ ...dto, userId, storedName: randomUUID(), uploaded: false }));
  }

  /** Not-yours and absent are the same 404. */
  async findOne(userId: string, id: string) {
    const row = await this.repo.findOneBy({ id, userId });
    if (!row) throw new NotFoundException('Attachment not found');
    return row;
  }

  /** Row only (tombstone via subscriber). Files are deleted by the caller after commit, or by the sweep. */
  async remove(userId: string, id: string): Promise<void> {
    await this.repo.remove(await this.findOne(userId, id));
  }

  /** Validates the bytes against the stored metadata, stores them, marks the row uploaded. Idempotent. */
  async upload(userId: string, id: string, data: Buffer, claimedSha?: string) {
    const row = await this.findOne(userId, id);
    const sha = createHash('sha256').update(data).digest('hex');
    if (row.uploaded) {
      if (sha === row.sha256) return { row, created: false };
      throw new ConflictException('This attachment already has different content');
    }
    const bad = (m: string) => new UnprocessableEntityException(m);
    const real = sniffMime(data);
    if (!real) throw new UnsupportedMediaTypeException('Only JPEG, PNG, WEBP and HEIC images are accepted');
    if (data.length !== row.size) throw bad('Size does not match the attachment');
    if (real !== row.mime) throw bad('Content type does not match the attachment');
    if (sha !== row.sha256 || (claimedSha && claimedSha.toLowerCase() !== sha)) throw bad('Checksum does not match');
    await store.write(userId, row.storedName, data);
    row.uploaded = true;
    return { row: await this.repo.save(row), created: true };
  }
}
