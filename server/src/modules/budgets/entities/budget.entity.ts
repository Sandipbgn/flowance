import { Entity, PrimaryGeneratedColumn, Column, CreateDateColumn, UpdateDateColumn, ManyToOne, JoinColumn } from 'typeorm';
import { Rev } from '../../sync/rev.column';
import { User } from '../../users/entities/user.entity';

/** Budget for a month or custom date range. category null = overall budget for all expenses. */
@Entity('budgets')
export class Budget {
  @PrimaryGeneratedColumn('uuid')
  id: string;

  @Column({ type: 'decimal', precision: 12, scale: 2, transformer: { to: (v) => v, from: (v) => (v == null ? v : Number(v)) } })
  amount: number;

  @Column({ type: 'varchar', nullable: true })
  category: string | null;

  @Column({ type: 'int' })
  month: number;

  /** Period covered, inclusive. Monthly budgets span the whole month; custom budgets any range. */
  @Column({ type: 'date', nullable: true })
  startDate: string;

  @Column({ type: 'date', nullable: true })
  endDate: string;

  @Column({ type: 'int' })
  year: number;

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
