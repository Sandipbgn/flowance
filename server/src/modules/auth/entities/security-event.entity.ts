import { Column, CreateDateColumn, Entity, Index, PrimaryGeneratedColumn } from 'typeorm';

export type SecurityEventType =
  | 'login_ok'
  | 'login_fail'
  | 'password_change'
  | 'refresh_reuse'
  | 'logout_all'
  | 'account_delete';

/** Audit trail. No FK on purpose (account_delete outlives the user). Never holds passwords, tokens or emails. */
@Entity('security_events')
@Index(['userId', 'createdAt'])
export class SecurityEvent {
  @PrimaryGeneratedColumn('uuid') id: string;
  @Column({ type: 'uuid' }) userId: string;
  @Column({ type: 'varchar', length: 20 }) type: SecurityEventType;
  @Column({ type: 'varchar', length: 64, nullable: true }) ip: string | null;
  @Column({ type: 'varchar', length: 200, nullable: true }) userAgent: string | null;
  @CreateDateColumn({ type: 'timestamptz' }) createdAt: Date;
}
