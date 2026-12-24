import { createReadStream, promises as fs } from 'fs';
import { join, resolve } from 'path';
import { environment } from '../../config/environment.config';

export const MIMES = ['image/jpeg', 'image/png', 'image/webp', 'image/heic'];
const HEIC_BRANDS = ['heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1'];

/** The real type from the first bytes; the client's claim is never used. */
export function sniffMime(b: Buffer): string | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'image/jpeg';
  if (b.length >= 8 && b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (b.length >= 12 && b.toString('latin1', 0, 4) === 'RIFF' && b.toString('latin1', 8, 12) === 'WEBP') return 'image/webp';
  if (b.length >= 12 && b.toString('latin1', 4, 8) === 'ftyp' && HEIC_BRANDS.includes(b.toString('latin1', 8, 12))) return 'image/heic';
  return null;
}

const root = () => resolve(environment.uploadDir);
const UUID = /^[0-9a-f-]{36}$/;
/** Both parts are server-held UUIDs (validated), so the result cannot leave the upload root. */
const pathOf = (userId: string, storedName: string) => {
  if (!UUID.test(userId) || !UUID.test(storedName)) throw new Error('bad path part');
  return join(root(), userId, `${storedName}.bin`);
};

export const store = {
  /** Atomic: temp file then rename, so a reader never sees a half-written image. */
  async write(userId: string, storedName: string, data: Buffer) {
    const final = pathOf(userId, storedName);
    await fs.mkdir(join(root(), userId), { recursive: true, mode: 0o700 });
    const tmp = `${final}.${process.pid}.${Date.now()}.tmp`;
    await fs.writeFile(tmp, data, { mode: 0o600 });
    await fs.rename(tmp, final);
  },
  stream: (userId: string, storedName: string) => createReadStream(pathOf(userId, storedName)),
  exists: (userId: string, storedName: string) => fs.access(pathOf(userId, storedName)).then(() => true, () => false),
  remove: (userId: string, storedName: string) => fs.rm(pathOf(userId, storedName), { force: true }),
  root,
};
