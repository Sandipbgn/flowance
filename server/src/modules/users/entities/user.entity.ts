import { Entity, PrimaryGeneratedColumn, Column, CreateDateColumn, UpdateDateColumn, BeforeInsert } from 'typeorm';
import { Exclude } from 'class-transformer';
import * as bcrypt from 'bcrypt';

export interface Preferences {
  currency: string;
  dateFormat: string;
  theme: 'light' | 'dark' | 'system';
  notifications: { budgetAlerts: boolean; summaryReminders: boolean };
}

export const DEFAULT_PREFERENCES: Preferences = {
  currency: 'NPR',
  dateFormat: 'YYYY-MM-DD',
  theme: 'system',
  notifications: { budgetAlerts: true, summaryReminders: true },
};

export const withDefaults = (p?: Partial<Preferences> | null): Preferences => ({
  ...DEFAULT_PREFERENCES,
  ...p,
  notifications: { ...DEFAULT_PREFERENCES.notifications, ...p?.notifications },
});

@Entity('users')
export class User {
  @PrimaryGeneratedColumn('uuid')
  id: string;

  @Column({ unique: true })
  email: string;

  @Column()
  firstName: string;

  @Column()
  lastName: string;

  @Column()
  @Exclude()
  password: string;

  @Column({ nullable: true })
  profilePicture?: string;

  @Column({ type: 'varchar', length: 20, nullable: true })
  phone?: string | null;

  @Column({ default: true })
  isActive: boolean;

  @Column({ default: false })
  isEmailVerified: boolean;

  @Column({ nullable: true, type: 'json' })
  financialGoals: any;

  @Column({ type: 'json', nullable: true })
  preferences: Partial<Preferences> | null;

  @Column({ default: false })
  dataPrivacyConsent: boolean;

  @CreateDateColumn()
  createdAt: Date;

  @UpdateDateColumn()
  updatedAt: Date;

  /** Hashed on insert only; password changes hash explicitly (a BeforeUpdate hook re-hashed the hash on every save). */
  /** Bumped on logout / password change: older tokens stop working. */
  @Exclude()
  @Column({ type: 'int', default: 0 })
  tokenVersion: number;

  @BeforeInsert()
  async hashPassword() {
    this.password = await bcrypt.hash(this.password, 12);
  }

  async validatePassword(password: string): Promise<boolean> {
    return bcrypt.compare(password, this.password);
  }

  get fullName(): string {
    return `${this.firstName} ${this.lastName}`;
  }
}