import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { api, type User } from './api';
import { type Budget, type Kind, type Notif, type Prefs, type Tx, today } from './lib';

/* eslint-disable @typescript-eslint/no-explicit-any */
const normTx = (kind: Kind, r: any): Tx => ({
  id: r.id, kind, category: r.category, title: r.description, amount: Number(r.amount),
  date: String(r.date).slice(0, 10), pay: (kind === 'expense' ? r.paymentMethod : r.receivingMethod) ?? '', note: r.note ?? '',
});
const normBudget = (r: any): Budget => ({ id: r.id, amount: Number(r.amount), category: r.category ?? null, spent: Number(r.spent) });

export interface NewTx { kind: Kind; amount: number; category: string; date: string; pay: string; note: string }

interface Ctx {
  user: User; txs: Tx[]; budgets: Budget[]; notifs: Notif[]; prefs: Prefs;
  expCats: string[]; incCats: string[]; pays: string[]; loading: boolean; error: string;
  reload: () => Promise<void>;
  addTx: (t: NewTx) => Promise<void>;
  setBudgetAmount: (id: string, amount: number) => Promise<void>;
  markAllRead: () => Promise<void>;
  savePrefs: (p: { currency?: string; notifications?: Partial<Prefs['notifications']> }) => Promise<void>;
}
const C = createContext<Ctx | null>(null);
export const useData = () => { const c = useContext(C); if (!c) throw new Error('no provider'); return c; };

const DEF_PREFS: Prefs = { currency: 'NPR', notifications: { budgetAlerts: true, summaryReminders: true } };

export function DataProvider({ user, children }: { user: User; children: ReactNode }) {
  const [txs, setTxs] = useState<Tx[]>([]);
  const [budgets, setBudgets] = useState<Budget[]>([]);
  const [notifs, setNotifs] = useState<Notif[]>([]);
  const [prefs, setPrefs] = useState<Prefs>(DEF_PREFS);
  const [expCats, setExp] = useState<string[]>([]);
  const [incCats, setInc] = useState<string[]>([]);
  const [pays, setPays] = useState<string[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const alive = useRef(true);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);

  const loadBudgets = useCallback(async () => {
    const d = new Date();
    const r = await api<any[]>('/budgets?month=' + (d.getMonth() + 1) + '&year=' + d.getFullYear());
    setBudgets(r.map(normBudget));
  }, []);

  const reload = useCallback(async () => {
    setError('');
    try {
      const [e, i, cats, pm, n, pr] = await Promise.all([
        api<any[]>('/expenses'), api<any[]>('/income'), api<any[]>('/categories'), api<any[]>('/payment-methods'),
        api<any[]>('/notifications'), api<Prefs>('/users/preferences'), loadBudgets(),
      ]);
      if (!alive.current) return;
      setTxs([...e.map((r) => normTx('expense', r)), ...i.map((r) => normTx('income', r))]);
      setExp(cats.filter((c) => c.type === 'expense').map((c) => c.name));
      setInc(cats.filter((c) => c.type === 'income').map((c) => c.name));
      setPays(pm.map((p) => p.name));
      setNotifs(n as Notif[]);
      setPrefs({ ...DEF_PREFS, ...pr, notifications: { ...DEF_PREFS.notifications, ...pr.notifications } });
    } catch (e) {
      if (alive.current) setError((e as Error).message);
    } finally {
      if (alive.current) setLoading(false);
    }
  }, [loadBudgets]);
  useEffect(() => { void reload(); }, [reload]);

  const addTx = useCallback(async (t: NewTx) => {
    const path = t.kind === 'expense' ? '/expenses' : '/income';
    const body: Record<string, unknown> = {
      amount: t.amount, description: t.note.trim() || t.category, category: t.category, date: t.date,
    };
    if (t.pay) body[t.kind === 'expense' ? 'paymentMethod' : 'receivingMethod'] = t.pay;
    const r = await api<any>(path, 'POST', body);
    setTxs((x) => [normTx(t.kind, r), ...x]);
    // budgets/notifications are derived server-side; refresh quietly
    void loadBudgets().catch(() => {});
    void api<Notif[]>('/notifications').then(setNotifs).catch(() => {});
  }, [loadBudgets]);

  const setBudgetAmount = useCallback(async (id: string, amount: number) => {
    await api('/budgets/' + id, 'PUT', { amount });
    await loadBudgets();
  }, [loadBudgets]);

  const markAllRead = useCallback(async () => {
    await api('/notifications/read-all', 'PUT');
    const now = new Date().toISOString();
    setNotifs((n) => n.map((x) => ({ ...x, readAt: x.readAt ?? now })));
  }, []);

  const savePrefs = useCallback(async (p: any) => {
    const next = { ...prefs, ...p, notifications: { ...prefs.notifications, ...p.notifications } };
    setPrefs(next);
    try { await api('/users/preferences', 'PUT', p); } catch (e) { setPrefs(prefs); throw e; }
  }, [prefs]);

  const v = useMemo(() => ({
    user, txs, budgets, notifs, prefs, expCats, incCats, pays, loading, error, reload, addTx, setBudgetAmount, markAllRead, savePrefs,
  }), [user, txs, budgets, notifs, prefs, expCats, incCats, pays, loading, error, reload, addTx, setBudgetAmount, markAllRead, savePrefs]);
  return <C.Provider value={v}>{children}</C.Provider>;
}

// ---- derived month numbers used by Home / Budget ----
export function useMonth() {
  const { txs, budgets } = useData();
  return useMemo(() => {
    const t = today(), prefix = t.slice(0, 7);
    const dom = Number(t.slice(8)), dim = new Date(Number(t.slice(0, 4)), Number(t.slice(5, 7)), 0).getDate();
    const month = txs.filter((x) => x.date.startsWith(prefix));
    const exp = month.filter((x) => x.kind === 'expense'), inc = month.filter((x) => x.kind === 'income');
    const spent = exp.reduce((a, x) => a + x.amount, 0), income = inc.reduce((a, x) => a + x.amount, 0);
    const byCat: Record<string, number> = {};
    exp.forEach((x) => { byCat[x.category] = (byCat[x.category] ?? 0) + x.amount; });
    const daily = Array.from({ length: dom }, (_, i) => exp.filter((x) => Number(x.date.slice(8)) === i + 1).reduce((a, x) => a + x.amount, 0));
    const overall = budgets.find((b) => b.category === null) ?? null;
    const catBudgets = budgets.filter((b) => b.category !== null);
    const limit = overall ? overall.amount : catBudgets.reduce((a, b) => a + b.amount, 0);
    const largest = exp.reduce<Tx | null>((m, x) => (!m || x.amount > m.amount ? x : m), null);
    return { dom, dim, daysLeft: dim - dom, spent, income, byCat, daily, overall, catBudgets, limit, exp, largest, monthTxs: month };
  }, [txs, budgets]);
}
