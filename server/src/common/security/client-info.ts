export interface ClientInfo {
  ip: string | null;
  userAgent: string | null;
}

/** IP + trimmed User-Agent for sessions and the security log. */
export function clientInfo(req: { ip?: string; headers?: Record<string, unknown> }): ClientInfo {
  const ua = req.headers?.['user-agent'];
  return { ip: req.ip?.slice(0, 64) ?? null, userAgent: typeof ua === 'string' ? ua.slice(0, 200) : null };
}
