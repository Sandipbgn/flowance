import { Column, CreateDateColumn, Entity, JoinColumn, ManyToOne, PrimaryGeneratedColumn, UpdateDateColumn } from 'typeorm';
import { Rev } from '../../sync/rev.column';
import { User } from '../../users/entities/user.entity';

const money = { to: (v) => v, from: (v) => (v == null ? v : Number(v)) };

@Entity('saving_goals')
export class SavingGoal {
  /** Client-generated UUID (offline create), so no @PrimaryGeneratedColumn default is relied on. */
  @PrimaryGeneratedColumn('uuid') id: string;
  @Column({ type: 'varchar', length: 40 }) name: string;
  @Column({ type: 'decimal', precision: 12, scale: 2, transformer: money }) targetAmount: number;
  @Column({ type: 'decimal', precision: 12, scale: 2, default: 0, transformer: money }) currentAmount: number;
  @Column({ type: 'date' }) targetDate: string;
  @Column({ type: 'text', nullable: true }) description?: string | null;
  @Column({ type: 'varchar', length: 50, nullable: true }) iconName?: string | null;

  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user: User;
  @Column() userId: string;

  @Rev() rev: number;
  @CreateDateColumn() createdAt: Date;
  @UpdateDateColumn() updatedAt: Date;
}
