// One fetch wrapper: Bearer header, single refresh+retry on 401, logout on refresh failure.
// Access token lives in memory only; refresh token in sessionStorage only. Nothing is logged.
const BASE = (import.meta.env.VITE_API_URL as string | undefined) || 'http://localhost:3200';
const RT = 'flowance.rt';

let access: string | null = null;
let onLogout: () => void = () => {};
export const setLogoutHandler = (fn: () => void) => { onLogout = fn; };

export class ApiError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

export interface User { id: string; email: string; firstName: string; lastName: string }
interface AuthRes { token: string; refreshToken: string; user: User }

export const hasSession = () => !!sessionStorage.getItem(RT);
export function clearSession() { access = null; sessionStorage.removeItem(RT); }
function store(r: AuthRes) { access = r.token; sessionStorage.setItem(RT, r.refreshToken); }

async function raw(path: string, method: string, body?: unknown, auth = true): Promise<Response> {
  const headers: Record<string, string> = {};
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (auth && access) headers.Authorization = 'Bearer ' + access;
  try {
    return await fetch(BASE + path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  } catch {
    throw new ApiError(0, 'Cannot reach the server. Check your connection.');
  }
}

let refreshing: Promise<boolean> | null = null;
export function refresh(): Promise<boolean> {
  refreshing ??= (async () => {
    const rt = sessionStorage.getItem(RT);
    if (!rt) return false;
    try {
      const res = await raw('/auth/refresh', 'POST', { refreshToken: rt }, false);
      if (!res.ok) return false;
      store((await res.json()) as AuthRes);
      return true;
    } catch { return false; }
    finally { refreshing = null; }
  })();
  return refreshing;
}

async function fail(res: Response): Promise<never> {
  let msg = 'Something went wrong (' + res.status + ')';
  try {
    const j = await res.json();
    const m = j?.message;
    if (typeof m === 'string') msg = m; else if (Array.isArray(m) && m.length) msg = String(m[0]);
  } catch { /* keep default */ }
  throw new ApiError(res.status, msg);
}

// soft401: a 401 that survives the refresh is a business error (e.g. wrong password), not a dead session.
export async function api<T = unknown>(path: string, method = 'GET', body?: unknown, soft401 = false): Promise<T> {
  let res = await raw(path, method, body);
  if (res.status === 401) {
    if (await refresh()) res = await raw(path, method, body);
    if (res.status === 401 && !soft401) { clearSession(); onLogout(); }
  }
  if (!res.ok) return fail(res);
  if (res.status === 204) return undefined as T;
  const text = await res.text();
  return (text ? JSON.parse(text) : undefined) as T;
}

export async function login(email: string, password: string): Promise<User> {
  const res = await raw('/auth/login', 'POST', { email, password }, false);
  if (!res.ok) return fail(res);
  const r = (await res.json()) as AuthRes; store(r); return r.user;
}
export async function register(b: { email: string; firstName: string; lastName: string; password: string }): Promise<User> {
  const res = await raw('/auth/register', 'POST', { ...b, dataPrivacyConsent: true }, false);
  if (!res.ok) return fail(res);
  const r = (await res.json()) as AuthRes; store(r); return r.user;
}
export function logout() { clearSession(); onLogout(); }
