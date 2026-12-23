import { Column, CreateDateColumn, Entity, Index, JoinColumn, ManyToOne, PrimaryColumn } from 'typeorm';
import { User } from '../users/entities/user.entity';

const big = { to: (v: number) => v, from: (v: string | null) => (v == null ? v : Number(v)) };

/** Per-user change counter (D10). The row lock taken by `rev = rev + 1` serialises one user's writes. */
@Entity('user_sync')
export class UserSync {
  @PrimaryColumn('uuid') userId: string;
  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user: User;
  @Column({ type: 'bigint', default: 0, transformer: big }) rev: number;
  /** Highest rev of a purged tombstone: a client cursor below it may have missed a delete → resetRequired. */
  @Column({ type: 'bigint', default: 0, transformer: big }) purgedRev: number;
}

/** A hard delete (D11). One row per (user, entity, id); re-deleting the same id moves it to the new rev. */
@Entity('sync_tombstones')
@Index('ix_sync_tombstones_user_rev', ['userId', 'rev'])
export class SyncTombstone {
  @PrimaryColumn('uuid') userId: string;
  @PrimaryColumn({ type: 'varchar', length: 16 }) entity: string;
  @PrimaryColumn('uuid') entityId: string;
  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user: User;
  @Column({ type: 'bigint', transformer: big }) rev: number;
  @CreateDateColumn({ type: 'timestamptz' }) createdAt: Date;
}

/** Applied push ops, so a retried opId answers `duplicate` with the original result. Purged after 7 days. */
@Entity('sync_ops')
export class SyncOp {
  @PrimaryColumn('uuid') userId: string;
  @PrimaryColumn('uuid') opId: string;
  @ManyToOne(() => User, { onDelete: 'CASCADE' })
  @JoinColumn({ name: 'userId' })
  user: User;
  @Column({ type: 'jsonb' }) result: Record<string, unknown>;
  @Index('ix_sync_ops_created') @CreateDateColumn({ type: 'timestamptz' }) createdAt: Date;
}
