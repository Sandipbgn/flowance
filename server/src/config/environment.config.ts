const prod = process.env.NODE_ENV === 'production';
const DEFAULT_SECRETS = ['flowance-secret-key', 'flowance-refresh-secret-key'];

/** In production a missing, short or well-known secret stops the server from starting. */
function secret(name: string, devFallback: string): string {
  const v = process.env[name];
  if (!prod) return v || devFallback;
  if (!v || v.length < 32 || DEFAULT_SECRETS.includes(v)) {
    throw new Error(`${name} must be set to a random value of at least 32 characters in production`);
  }
  return v;
}

const jwtSecret = secret('JWT_SECRET', DEFAULT_SECRETS[0]);
const jwtRefreshSecret = secret('JWT_REFRESH_SECRET', DEFAULT_SECRETS[1]);
if (prod && jwtSecret === jwtRefreshSecret) {
  throw new Error('JWT_SECRET and JWT_REFRESH_SECRET must be different');
}

/** "15m", "30d", "3600" → seconds; throws on anything else so a typo cannot silently disable expiry. */
export function toSeconds(v: string): number {
  const m = /^(\d+)([smhd]?)$/.exec(v.trim());
  if (!m) throw new Error(`Invalid duration "${v}" (use e.g. 15m, 1h, 30d)`);
  return Number(m[1]) * ({ '': 1, s: 1, m: 60, h: 3600, d: 86400 } as Record<string, number>)[m[2]];
}

/** CORS_ORIGINS: comma-separated bare http(s) origins. No wildcard; https only in production. */
export function parseCorsOrigins(raw: string | undefined, production: boolean): string[] {
  return (raw ?? '')
    .split(',')
    .map((o) => o.trim())
    .filter(Boolean)
    .map((o) => {
      let u: URL;
      try {
        u = new URL(o);
      } catch {
        throw new Error(`CORS_ORIGINS: "${o}" is not a valid origin`);
      }
      if (o.includes('*') || !['http:', 'https:'].includes(u.protocol) || u.origin !== o) {
        throw new Error(`CORS_ORIGINS: "${o}" must be a bare http(s) origin (scheme://host[:port], no path, no wildcard)`);
      }
      if (production && u.protocol !== 'https:') throw new Error(`CORS_ORIGINS: "${o}" must be https in production`);
      return o;
    });
}

const jwtExpiresIn = process.env.JWT_EXPIRES_IN || '15m';
const jwtRefreshExpiresIn = process.env.JWT_REFRESH_EXPIRES_IN || '30d';
if (toSeconds(jwtRefreshExpiresIn) < toSeconds(jwtExpiresIn)) {
  throw new Error('JWT_REFRESH_EXPIRES_IN must not be shorter than JWT_EXPIRES_IN');
}
if (prod && (!process.env.DB_PASSWORD || process.env.DB_PASSWORD === 'postgres')) {
  console.warn('[config] DB_PASSWORD is missing or the default "postgres" in production. Set a strong one.');
}

/** Where attachment bytes live. Production needs an explicit absolute path (a mounted volume); dev/test default to ./uploads. */
function uploadDir(): string {
  const v = process.env.UPLOAD_DIR?.trim();
  if (!v) {
    if (prod) throw new Error('UPLOAD_DIR must be set in production (absolute path of a writable volume)');
    return process.env.NODE_ENV === 'test' ? require('path').join(require('os').tmpdir(), `flowance-uploads-${process.pid}`) : './uploads';
  }
  if (v.includes('\0') || (prod && !require('path').isAbsolute(v))) throw new Error('UPLOAD_DIR must be an absolute path without NUL bytes');
  return v;
}

/** Voice transactions (phase 5). No GEMINI_API_KEY = feature off. Values are never logged. */
function intEnv(name: string, def: number, min: number, max: number): number {
  const raw = process.env[name]?.trim();
  if (!raw) return def;
  const n = Number(raw);
  if (!Number.isInteger(n) || n < min || n > max) throw new Error(`${name} must be an integer between ${min} and ${max}`);
  return n;
}
function voiceModel(): string {
  const v = process.env.VOICE_MODEL?.trim() || 'gemini-3.5-flash';
  if (!/^[A-Za-z0-9._-]{1,64}$/.test(v)) throw new Error('VOICE_MODEL must be a plain model id such as gemini-3.5-flash');
  return v;
}
const voice = {
  geminiApiKey: process.env.GEMINI_API_KEY?.trim() || undefined,
  model: voiceModel(),
  maxSeconds: intEnv('VOICE_MAX_SECONDS', 180, 5, 600),
  maxBytes: intEnv('VOICE_MAX_BYTES', 6 * 1024 * 1024, 64 * 1024, 25 * 1024 * 1024),
  // Cost control (all per process, see voice.rate-limit.ts / voice.gate.ts). Tests default to "unlimited" per-user limits.
  ratePerMin: intEnv('VOICE_RATE_PER_MIN', process.env.NODE_ENV === 'test' ? 100000 : 10, 1, 100000),
  ratePerHour: intEnv('VOICE_RATE_PER_HOUR', process.env.NODE_ENV === 'test' ? 100000 : 60, 1, 100000),
  ratePerDay: intEnv('VOICE_RATE_PER_DAY', process.env.NODE_ENV === 'test' ? 100000 : 100, 1, 100000),
  maxConcurrent: intEnv('VOICE_MAX_CONCURRENT', 4, 1, 100),
  dailyBudget: intEnv('VOICE_DAILY_BUDGET', 2000, 1, 1_000_000),
};

export const environment = {
  voice,
  uploadDir: uploadDir(),
  corsOrigins: parseCorsOrigins(process.env.CORS_ORIGINS, prod),
  jwtIssuer: 'flowance',
  jwtAudience: 'flowance-api',
  jwtRefreshAudience: 'flowance-refresh',
  production: prod,
  port: parseInt(process.env.PORT || '3000', 10),
  jwtSecret,
  jwtExpiresIn,
  jwtRefreshSecret,
  jwtRefreshExpiresIn,
  bcryptRounds: 12,
  database: {
    type: process.env.DB_TYPE || 'postgres',
    host: process.env.DB_HOST || 'localhost',
    port: parseInt(process.env.DB_PORT || '5432', 10),
    username: process.env.DB_USERNAME || 'postgres',
    password: process.env.DB_PASSWORD || 'postgres',
    database: process.env.DB_NAME || 'flowance',
    // Auto schema sync is for development. In production set DB_SYNC=true only for the one deploy that needs it.
    synchronize: process.env.DB_SYNC ? process.env.DB_SYNC === 'true' : !prod,
    logging: process.env.DB_LOGGING === 'true',
  },
};
