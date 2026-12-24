import { Exclude } from 'class-transformer';
import { Column, CreateDateColumn, Entity, Index, JoinColumn, ManyToOne, PrimaryColumn } from 'typeorm';
import { Rev } from '../../sync/rev.column';
import { User } from '../../users/entities/user.entity';

export const OWNER_TYPES = ['expense', 'income'] as const;
export type OwnerType = (typeof OWNER_TYPES)[number];

/** Metadata of one bill/image. The bytes live under UPLOAD_DIR (see AttachmentStore). Immutable once created. */
@Entity('attachments')
@Index('ix_attachments_owner', ['userId', 'ownerId'])
export class Attachment {
  /** Client-generated UUID (offline create). */
  @PrimaryColumn('uuid') id: string;
  @Column({ type: 'varchar', length: 16 }) ownerType: OwnerType;
  @Column({ type: 'uuid' }) ownerId: string;
  /** Validated by magic bytes at upload; the client's declared value must match. */
  @Column({ type: 'varchar', length: 24 }) mime: string;
  @Column({ type: 'int' }) size: number;
  @Column({ type: 'char', length: 64 }) sha256: string;
  /** True once the bytes are stored. */
  @Column({ type: 'boolean', default: false }) uploaded: boolean;
  /** Server-generated file name; never serialised. */
  @Exclude() @Column({ type: 'uuid' }) storedName: string;

  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user: User;
  @Column() userId: string;

  @Rev() rev: number;
  @CreateDateColumn() createdAt: Date;
}
