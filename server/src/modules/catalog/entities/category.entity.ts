import { Column, CreateDateColumn, Entity, JoinColumn, ManyToOne, PrimaryGeneratedColumn } from 'typeorm';
import { Rev } from '../../sync/rev.column';
import { User } from '../../users/entities/user.entity';

export type CategoryType = 'income' | 'expense';

/** userId null = default category visible to everyone. */
@Entity('categories')
export class Category {
  @PrimaryGeneratedColumn('uuid') id: string;
  @Column() name: string;
  @Column({ type: 'varchar' }) type: CategoryType;
  /** User-chosen position within the type (1..n); 0 = never ordered (ties fall back to name). */
  @Column({ type: 'int', default: 0 }) sortOrder: number;
  @Column({ type: 'uuid', nullable: true }) userId: string | null;
  @ManyToOne(() => User, { onDelete: 'CASCADE', nullable: true })
  @JoinColumn({ name: 'userId' })
  user?: User;
  @Rev() rev: number;
  @CreateDateColumn() createdAt: Date;
}
