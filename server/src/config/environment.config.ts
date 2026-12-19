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

export const environment = {
  production: prod,
  port: parseInt(process.env.PORT || '3000', 10),
  jwtSecret,
  jwtExpiresIn: process.env.JWT_EXPIRES_IN || '1h',
  jwtRefreshSecret,
  jwtRefreshExpiresIn: process.env.JWT_REFRESH_EXPIRES_IN || '30d',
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
