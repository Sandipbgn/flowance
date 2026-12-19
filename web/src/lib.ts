// Shared types, formatting, category look, chart helpers.
export type Kind = 'expense' | 'income';
export interface Tx { id: string; kind: Kind; category: string; title: string; amount: number; date: string; pay: string; note: string }
export interface Budget { id: string; amount: number; category: string | null; spent: number }
export interface Notif { id: string; type: string; severity: string; message: string; readAt: string | null; createdAt: string }
export interface Prefs { currency: string; notifications: { budgetAlerts: boolean; summaryReminders: boolean } }

// ---- dates (local calendar days as YYYY-MM-DD) ----
const p2 = (n: number) => String(n).padStart(2, '0');
export const ymd = (d: Date) => d.getFullYear() + '-' + p2(d.getMonth() + 1) + '-' + p2(d.getDate());
export const parseYmd = (s: string) => { const [y, m, d] = s.split('-').map(Number); return new Date(y, m - 1, d); };
export const addDays = (s: string, n: number) => { const d = parseYmd(s); d.setDate(d.getDate() + n); return ymd(d); };
export const today = () => ymd(new Date());
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export const monthName = (m: number) => MON[m];
export function dayLabel(s: string) {
  const t = today();
  if (s === t) return 'Today';
  if (s === addDays(t, -1)) return 'Yesterday';
  const d = parseYmd(s);
  return MON[d.getMonth()] + ' ' + d.getDate();
}

// ---- money ----
const CUR: Record<string, { sym: string; loc: string }> = {
  NPR: { sym: 'Rs ', loc: 'en-IN' }, USD: { sym: '$', loc: 'en-US' }, EUR: { sym: '€', loc: 'en-US' },
};
export const CURRENCIES = ['NPR', 'USD', 'EUR'];
export function money(n: number, cur: string, dec?: number) {
  const c = CUR[cur] ?? { sym: cur + ' ', loc: 'en-US' };
  const d = dec ?? (Number.isInteger(n) ? 0 : 2);
  return c.sym + n.toLocaleString(c.loc, { minimumFractionDigits: d, maximumFractionDigits: d });
}
export function moneyShort(n: number, cur: string) {
  if (cur !== 'NPR') return money(n, cur, 0);
  return n >= 100000 ? 'Rs ' + (n / 100000).toFixed(2) + 'L' : n >= 1000 ? 'Rs ' + (n / 1000).toFixed(1) + 'k' : 'Rs ' + Math.round(n);
}
export const currencySymbol = (cur: string) => (CUR[cur]?.sym ?? cur + ' ').trim();

// ---- category look (names come from the API; icon/colour by keyword, hashed fallback) ----
const ICONS: Record<string, string> = {
  food: 'M4 3v7a2 2 0 0 0 2 2 2 2 0 0 0 2-2V3 M6 3v18 M18 3c-2 1.5-3 4-3 7 0 1.5 1 2.5 3 2.5V21',
  transport: 'M5 17h14V7a3 3 0 0 0-3-3H8a3 3 0 0 0-3 3z M5 11h14 M8 20v-3 M16 20v-3 M8.5 14h.01 M15.5 14h.01',
  shopping: 'M5 8h14l-1 12H6z M9 8V6a3 3 0 0 1 6 0v2',
  fun: 'M4 5h16v14H4z M4 9h16 M9 5v4 M15 5v4 M10 13l4 2-4 2z',
  health: 'M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z',
  bills: 'M6 3h12v18l-3-2-3 2-3-2-3 2z M9 8h6 M9 12h6',
  salary: 'M3 17l6-6 4 4 8-8 M15 7h6v6',
  freelance: 'M4 8h16v11H4z M9 8V6h6v2 M4 13h16',
  business: 'M4 9l1-4h14l1 4 M5 9v10h14V9 M9 19v-5h6v5',
  gift: 'M4 10h16v10H4z M3 7h18v3H3z M12 7v13 M12 7c-2-4-6-3-5 0 M12 7c2-4 6-3 5 0',
  interest: 'M6 18L18 6 M7.5 8h.01 M16.5 17h.01',
  home: 'M4 11l8-7 8 7v9a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1z',
  other: 'M6 12h.01 M12 12h.01 M18 12h.01',
};
const KEYS: [RegExp, string, string][] = [
  [/food|dining|grocer|restaurant/, 'food', '#E8731A'], [/transport|travel|fuel/, 'transport', '#4F5BD5'],
  [/shop|personal|cloth/, 'shopping', '#1F9D4D'], [/fun|entertain|movie/, 'fun', '#D63BC9'],
  [/health|medic|pet/, 'health', '#0E9E9C'], [/bill|util|insur|debt|educat|phone/, 'bills', '#7C45D6'],
  [/hous|rent/, 'home', '#B8541F'], [/salary|wage/, 'salary', '#1E8E4A'], [/freelance|side|project/, 'freelance', '#4F5BD5'],
  [/business/, 'business', '#E8731A'], [/gift/, 'gift', '#D63BC9'], [/interest|invest|dividend/, 'interest', '#0E9E9C'],
];
const PALETTE = ['#E8731A', '#4F5BD5', '#1F9D4D', '#D63BC9', '#0E9E9C', '#7C45D6', '#B8541F', '#2F7DD1'];
export function look(cat: string) {
  const n = cat.toLowerCase();
  for (const [re, icon, color] of KEYS) if (re.test(n)) return { icon: ICONS[icon], color, tint: color + '1F' };
  let h = 0; for (const ch of n) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  const color = PALETTE[h % PALETTE.length];
  return { icon: ICONS.other, color, tint: color + '1F' };
}
export const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

// ---- charts: smooth SVG path ----
function smooth(pts: number[][]) {
  let d = 'M' + pts[0][0] + ',' + pts[0][1];
  for (let i = 0; i < pts.length - 1; i++) {
    const p0 = pts[i - 1] || pts[i], p1 = pts[i], p2 = pts[i + 1], p3 = pts[i + 2] || p2;
    d += ' C' + (p1[0] + (p2[0] - p0[0]) / 6) + ',' + (p1[1] + (p2[1] - p0[1]) / 6) + ' ' + (p2[0] - (p3[0] - p1[0]) / 6) + ',' + (p2[1] - (p3[1] - p1[1]) / 6) + ' ' + p2[0] + ',' + p2[1];
  }
  return d;
}
export function chart(vals: number[], W: number, H: number, pad: number) {
  const v = vals.length > 1 ? vals : [0, ...vals, 0];
  const max = Math.max(...v, 1);
  const pts = v.map((x, i) => [+(i * (W / (v.length - 1))).toFixed(1), +(H - pad - (x / max) * (H - 2 * pad)).toFixed(1)]);
  const line = smooth(pts);
  return { line, area: line + ' L' + W + ',' + H + ' L0,' + H + ' Z' };
}

// ---- input validation (server stays the authority) ----
export const NOTE_MAX = 100;
export function pressKey(a: string, k: string) {
  if (k === 'b') return a.length > 1 ? a.slice(0, -1) : '0';
  if (k === '.') return a.includes('.') ? a : a + '.';
  if (a === '0') return k;
  if (a.replace('.', '').length >= 9) return a;
  if (a.includes('.') && a.split('.')[1].length >= 2) return a;
  return a + k;
}
