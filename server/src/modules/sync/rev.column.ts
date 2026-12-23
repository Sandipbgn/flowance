import { Column } from 'typeorm';

/** Per-user revision of the row's last write (stamped by RevSubscriber). 0 = not yet backfilled. bigint arrives as text, hence the transformer. */
export const Rev = () =>
  Column({ type: 'bigint', default: 0, transformer: { to: (v: number) => v, from: (v: string | null) => (v == null ? v : Number(v)) } });
