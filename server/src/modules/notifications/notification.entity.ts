import { Column, CreateDateColumn, Entity, Index, JoinColumn, ManyToOne, PrimaryGeneratedColumn } from 'typeorm';
import { User } from '../users/entities/user.entity';

/** `key` makes generation idempotent: one row per user per event (e.g. "budget:<id>:near", "summary:2026-11"). */
@Entity('notifications')
@Index(['userId', 'key'], { unique: true })
export class Notification {
  @PrimaryGeneratedColumn('uuid') id: string;
  @Column() userId: string;
  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user?: User;
  @Column() key: string;
  @Column() type: string;
  @Column() severity: string;
  @Column({ type: 'text' }) message: string;
  @Column({ type: 'json', nullable: true }) data: Record<string, unknown> | null;
  @Column({ type: 'timestamp', nullable: true }) readAt: Date | null;
  @CreateDateColumn() createdAt: Date;
}
