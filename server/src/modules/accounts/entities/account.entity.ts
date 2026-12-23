import { Entity, PrimaryGeneratedColumn, Column, CreateDateColumn, UpdateDateColumn, ManyToOne, JoinColumn } from 'typeorm';
import { Rev } from '../../sync/rev.column';
import { User } from '../../users/entities/user.entity';

export const ACCOUNT_TYPES = ['cash', 'bank', 'wallet', 'card', 'other'] as const;

@Entity('accounts')
export class Account {
  @PrimaryGeneratedColumn('uuid')
  id: string;

  @Column({ type: 'varchar', length: 40 })
  name: string;

  @Column({ type: 'varchar', length: 10, default: 'other' })
  type: (typeof ACCOUNT_TYPES)[number];

  @Column({ type: 'decimal', precision: 12, scale: 2, default: 0, transformer: { to: (v) => v, from: (v) => (v == null ? v : Number(v)) } })
  openingBalance: number;

  @Column({ default: false })
  archived: boolean;

  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user: User;

  @Column()
  userId: string;

  @Rev()
  rev: number;

  @CreateDateColumn()
  createdAt: Date;

  @UpdateDateColumn()
  updatedAt: Date;
}
