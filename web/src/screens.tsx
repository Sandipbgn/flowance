import { useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { api, logout } from './api';
import { CURRENCIES, addDays, cap, chart, dayLabel, look, money, moneyShort, monthName, parseYmd, today, ymd, type Tx } from './lib';
import { useData, useMonth } from './store';
import { BackHeader, CatBadge, Empty, I, Icon, Seg, TxRow, useToast } from './ui';

const initials = (f: string, l: string) => ((f[0] ?? '') + (l[0] ?? '')).toUpperCase() || '?';
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const monthTitle = () => { const d = new Date(); return MONTHS[d.getMonth()] + ' ' + d.getFullYear(); };

function Trend({ vals, h, id, label }: { vals: number[]; h: number; id: string; label: string }) {
  const c = useMemo(() => chart(vals, 320, h, h > 100 ? 10 : 8), [vals, h]);
  return (
    <svg viewBox={`0 0 320 ${h}`} preserveAspectRatio="none" className="trend" style={{ height: h }} role="img" aria-label={label}>
      <defs><linearGradient id={id} x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#6366F1" stopOpacity=".28" /><stop offset="1" stopColor="#6366F1" stopOpacity="0" /></linearGradient></defs>
      <path d={c.area} fill={`url(#${id})`} /><path d={c.line} fill="none" stroke="#4F4FD8" strokeWidth="2.2" strokeLinecap="round" vectorEffect="non-scaling-stroke" />
    </svg>
  );
}

const barColor = (p: number) => (p >= 100 ? 'var(--exp)' : p >= 80 ? '#E8931A' : 'var(--indigo)');

// ================= HOME =================
export function Home() {
  const { user, prefs, notifs, txs } = useData();
  const m = useMonth();
  const cur = prefs.currency;
  const unread = notifs.some((n) => !n.readAt);
  const pct = m.limit > 0 ? Math.round((m.spent / m.limit) * 100) : 0;
  const whole = money(Math.floor(m.spent), cur, 0);
  const dec = '.' + m.spent.toFixed(2).split('.')[1];
  const safe = m.limit > 0 && m.daysLeft > 0 ? Math.max(0, Math.round((m.limit - m.spent) / m.daysLeft)) : 0;
  const cards = (m.catBudgets.length ? m.catBudgets.map((b) => ({ name: b.category as string, spent: m.byCat[b.category as string] ?? 0, limit: b.amount }))
    : Object.entries(m.byCat).map(([name, spent]) => ({ name, spent, limit: 0 }))
  ).sort((a, b) => (b.limit ? b.spent / b.limit : b.spent) - (a.limit ? a.spent / a.limit : a.spent));
  const latest = [...txs].sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0)).slice(0, 5);
  const d = new Date();
  return (
    <div className="home">
      <div className="hero">
        <div className="hero-top">
          <div className="av glass">{initials(user.firstName, user.lastName)}</div>
          <div className="pill glass">{monthTitle()}<Icon d={I.down} size={14} sw={2.4} /></div>
          <Link to="/notifications" className="roundbtn glass relpos" aria-label="Notifications"><Icon d={I.bell} />{unread && <span className="dot" />}</Link>
        </div>
        <div className="hero-l">Spent this month</div>
        <div className="hero-n">{whole}<span style={{ opacity: .6 }}>{dec}</span></div>
        <div className="hero-s">{m.limit > 0 ? `of ${money(m.limit, cur)} budget • ${pct}% • ` : ''}{m.daysLeft} days left</div>
        <div className="stats glass">
          <div><div className="k">Daily average</div><div className="v">{money(Math.round(m.spent / m.dom), cur)}</div><div className="k2">{m.limit > 0 ? `Safe: ${money(safe, cur)}/day` : 'Set a budget for a safe pace'}</div></div>
          <div className="mid"><div className="k">Transactions</div><div className="v">{m.exp.length}</div><div className="k2">this month</div></div>
          <div><div className="k">Largest expense</div><div className="v">{money(m.largest?.amount ?? 0, cur)}</div><div className="k2 ell">{m.largest?.title ?? '—'}</div></div>
        </div>
      </div>
      <div className="sheet">
        <div className="home-grid">
          <div className="col">
            <div className="card">
              <div className="between"><b>Spending Trend • {MONTHS[d.getMonth()]}</b><span className="ind small">{money(0, cur)} — {money(Math.max(...m.daily, 0), cur)} daily</span></div>
              <Trend vals={m.daily} h={96} id="gH" label="Daily spending trend this month" />
              <div className="axis"><span>{monthName(d.getMonth())} 1</span><span>{monthName(d.getMonth())} 5</span><span>{monthName(d.getMonth())} 10</span><span>{monthName(d.getMonth())} 15</span><span>Now</span></div>
            </div>
            <div>
              <div className="sec"><h2>Categories</h2><Link to="/insight" className="lnk">View all</Link></div>
              {cards.length === 0 ? <Empty>No spending yet this month.</Empty> : (
                <div className="hs">
                  {cards.map((c) => {
                    const p = c.limit ? Math.round((c.spent / c.limit) * 100) : 0; const l = look(c.name);
                    return (
                      <div className="card catcard" key={c.name}>
                        <div className="cn"><span className="d8" style={{ background: l.color }} />{cap(c.name)}</div>
                        <div className="cv">{money(c.spent, cur)}</div>
                        <div className="bar"><i style={{ width: Math.min(100, p) + '%', background: l.color }} /></div>
                        <div className="between small"><b style={{ color: p >= 85 ? 'var(--exp)' : 'var(--indigo)' }}>{c.limit ? p + '%' : '—'}</b><span className="mut">{c.limit ? 'of ' + money(c.limit, cur) : 'no limit'}</span></div>
                      </div>
                    );
                  })}
                </div>
              )}
            </div>
          </div>
          <div className="col">
            <div className="sec"><h2>Latest</h2><Link to="/activity" className="lnk">View all</Link></div>
            <div className="card flush">{latest.length ? latest.map((t) => <TxRow key={t.kind + t.id} t={t} />) : <Empty>No transactions yet. Tap + to add one.</Empty>}</div>
          </div>
        </div>
      </div>
    </div>
  );
}

// ================= INSIGHT =================
type Range = 'month' | 'quarter' | 'year';
const daysBetween = (a: string, b: string) => Math.round((parseYmd(b).getTime() - parseYmd(a).getTime()) / 864e5);

export function Insight() {
  const { txs, prefs, budgets } = useData();
  const m = useMonth();
  const cur = prefs.currency;
  const [range, setRange] = useState<Range>('month');
  const [tips, setTips] = useState<{ severity: string; message: string }[]>([]);
  useEffect(() => { api<{ severity: string; message: string }[]>('/insights').then(setTips).catch(() => {}); }, []);

  const r = useMemo(() => {
    const now = new Date(), t = today();
    let start: string, pStart: string, pEnd: string, buckets: number, idx: (d: string) => number, labels: string[], label: string, vs: string;
    if (range === 'month') {
      start = ymd(new Date(now.getFullYear(), now.getMonth(), 1)); pStart = ymd(new Date(now.getFullYear(), now.getMonth() - 1, 1)); pEnd = addDays(start, -1);
      buckets = now.getDate(); idx = (d) => Number(d.slice(8)) - 1;
      const mn = monthName(now.getMonth()); labels = [mn + ' 1', mn + ' 5', mn + ' 10', mn + ' 15', 'Now']; label = MONTHS[now.getMonth()] + ' spending so far'; vs = 'vs last month';
    } else if (range === 'quarter') {
      start = ymd(new Date(now.getFullYear(), now.getMonth() - 2, 1)); pStart = ymd(new Date(now.getFullYear(), now.getMonth() - 5, 1)); pEnd = addDays(start, -1);
      buckets = Math.floor(daysBetween(start, t) / 7) + 1; idx = (d) => Math.floor(daysBetween(start, d) / 7);
      labels = [-2, -1, 0].map((o) => monthName(new Date(now.getFullYear(), now.getMonth() + o, 1).getMonth())).concat('Now'); label = 'Last 3 months of spending'; vs = 'vs last quarter';
    } else {
      start = ymd(new Date(now.getFullYear(), 0, 1)); pStart = ymd(new Date(now.getFullYear() - 1, 0, 1)); pEnd = ymd(new Date(now.getFullYear() - 1, 11, 31));
      buckets = now.getMonth() + 1; idx = (d) => Number(d.slice(5, 7)) - 1;
      labels = ['Jan', 'Mar', 'May', 'Jul', 'Sep', 'Now']; label = now.getFullYear() + ' spending so far'; vs = 'vs ' + (now.getFullYear() - 1);
    }
    const inR = (x: Tx) => x.date >= start && x.date <= t;
    const vals = Array<number>(Math.max(buckets, 1)).fill(0);
    let spent = 0, income = 0; const byCat: Record<string, number> = {};
    for (const x of txs) {
      if (!inR(x)) continue;
      if (x.kind === 'income') { income += x.amount; continue; }
      spent += x.amount; byCat[x.category] = (byCat[x.category] ?? 0) + x.amount;
      const i = idx(x.date); if (i >= 0 && i < vals.length) vals[i] += x.amount;
    }
    const prev = txs.filter((x) => x.kind === 'expense' && x.date >= pStart && x.date <= pEnd).reduce((a, x) => a + x.amount, 0);
    return { vals, spent, income, byCat, prev, labels, label, vs };
  }, [txs, range]);

  const delta = r.prev > 0 ? ((r.spent - r.prev) / r.prev) * 100 : null;
  const cats = Object.entries(r.byCat).sort((a, b) => b[1] - a[1]);
  const maxCat = Math.max(...cats.map((c) => c[1]), 1);
  const goals = budgets.filter((b) => b.category).map((b) => ({ name: b.category as string, spent: m.byCat[b.category as string] ?? 0, limit: b.amount }));
  return (
    <div className="page">
      <div className="ph"><h1>Insight</h1><span className="mut small">Spending patterns &amp; goals</span></div>
      <Seg label="Range" value={range} onChange={setRange} items={[['month', 'Month'], ['quarter', 'Quarter'], ['year', 'Year']]} />
      <div className="grid2">
        <div className="card">
          <div className="big">{money(r.spent, cur)}</div>
          <div className="between"><span className="mut">{r.label}</span>
            {delta !== null && <span className="chip-d" style={delta > 0 ? { background: '#FDECEA', color: '#B42318' } : { background: '#E3F6EA', color: '#157A3C' }}>{(delta >= 0 ? '+' : '−') + Math.abs(delta).toFixed(0)}% {r.vs}</span>}</div>
          <Trend vals={r.vals} h={120} id="gI" label="Spending over the selected period" />
          <div className="axis">{r.labels.map((l, i) => <span key={i}>{l}</span>)}</div>
        </div>
        <div className="col">
          <div className="tri">
            <div className="card sm"><div className="mut small">Income</div><div className="tv" style={{ color: 'var(--inc)' }}>{moneyShort(r.income, cur)}</div></div>
            <div className="card sm"><div className="mut small">Spent</div><div className="tv">{moneyShort(r.spent, cur)}</div></div>
            <div className="card sm"><div className="mut small">Saved</div><div className="tv" style={{ color: 'var(--indigo)' }}>{moneyShort(r.income - r.spent, cur)}</div></div>
          </div>
          <div className="card">
            <h3>Category Breakdown</h3>
            {cats.length === 0 && <Empty>No spending in this period.</Empty>}
            {cats.map(([c, v]) => (
              <div className="brow" key={c}><CatBadge cat={c} size={30} /><div className="bn ell">{cap(c)}</div>
                <div className="bar grow"><i style={{ width: Math.round((v / maxCat) * 100) + '%', background: look(c).color }} /></div><div className="bv">{moneyShort(v, cur)}</div></div>
            ))}
          </div>
        </div>
      </div>
      <div className="grid2">
        <div className="card">
          <h3>Budget Goals</h3>
          {goals.length === 0 && <Empty>No category budgets this month.</Empty>}
          {goals.map((g) => { const p = Math.round((g.spent / g.limit) * 100); return (
            <div className="goal" key={g.name}><div className="between"><b>{cap(g.name)}</b><span><b>{money(g.spent, cur)}</b> <span className="mut">/ {money(g.limit, cur)}</span></span></div>
              <div className="bar"><i style={{ width: Math.min(100, p) + '%', background: barColor(p) }} /></div></div>); })}
        </div>
        {tips.length > 0 && (
          <div className="card"><h3>Highlights</h3>
            {tips.map((t, i) => <div className="tip" key={i}><span className="sev" style={{ background: t.severity === 'critical' ? 'var(--exp)' : t.severity === 'warning' ? '#E8931A' : 'var(--indigo)' }} />{t.message}</div>)}
          </div>
        )}
      </div>
    </div>
  );
}

// ================= BUDGET =================
export function BudgetPage() {
  const { prefs, setBudgetAmount } = useData();
  const m = useMonth();
  const toast = useToast();
  const cur = prefs.currency;
  const [busy, setBusy] = useState('');
  const left = m.limit - m.spent, over = left < 0;
  const pct = m.limit > 0 ? Math.round((m.spent / m.limit) * 100) : 0;
  const pace = Math.round((m.dom / m.dim) * 100);
  const ahead = m.limit > 0 && m.spent / m.limit > m.dom / m.dim + 0.05;
  const rows = m.catBudgets.map((b) => ({ b, name: b.category as string, spent: m.byCat[b.category as string] ?? 0 }))
    .sort((a, c) => c.spent / c.b.amount - a.spent / a.b.amount);
  async function bump(id: string, amount: number) {
    setBusy(id);
    try { await setBudgetAmount(id, Math.max(1000, amount)); } catch (e) { toast((e as Error).message); } finally { setBusy(''); }
  }
  return (
    <div className="page">
      <div className="ph"><h1>Budget</h1><span className="mut small">{monthTitle()}</span></div>
      {m.limit === 0 ? <Empty>No budget set for this month yet.</Empty> : (
        <div className="card" style={{ padding: 20 }}>
          <div className="mut" style={{ fontWeight: 600 }}>{over ? 'Over budget by' : 'Left to spend'}</div>
          <div className="big2" style={{ color: over ? 'var(--exp)' : 'var(--ink)' }}>{money(Math.abs(left), cur)}</div>
          <div className="pace">
            <div className="trk" /><div className="fil" style={{ width: Math.min(100, pct) + '%', background: barColor(pct) }} />
            <div className="tick" style={{ left: pace + '%' }} />
          </div>
          <div className="mut small" style={{ marginTop: 8, lineHeight: 1.5 }}>
            You have used {pct}% of your budget and {pace}% of the month has passed: {ahead ? 'spending is ahead of pace.' : 'on track.'} The dark tick marks today.
          </div>
        </div>
      )}
      {rows.length > 0 && <h2 style={{ margin: '4px 0 -4px' }}>Limits by category</h2>}
      <div className="cardgrid">
        {rows.map(({ b, name, spent }) => {
          const p = Math.round((spent / b.amount) * 100), l = b.amount - spent, o = l < 0, near = !o && p >= 80;
          return (
            <div className="card" key={b.id} style={{ padding: '14px 16px' }}>
              <div className="row nb">
                <CatBadge cat={name} />
                <div className="grow"><b>{cap(name)}</b><div className="small" style={{ fontWeight: 600, color: o ? 'var(--exp)' : near ? '#B86E00' : 'var(--inc)' }}>{o ? 'Over by ' + money(-l, cur) : near ? 'Close to the limit' : 'On track'}</div></div>
                <div style={{ textAlign: 'right' }}><div className="lv" style={{ color: o ? 'var(--exp)' : 'var(--ink)' }}>{money(Math.abs(l), cur)}</div><div className="mut" style={{ fontSize: 11.5 }}>{o ? 'over' : 'left'}</div></div>
              </div>
              <div className="bar mt"><i style={{ width: Math.min(100, p) + '%', background: barColor(p) }} /></div>
              <div className="between" style={{ marginTop: 6 }}>
                <span className="mut small">{money(spent, cur)} of {money(b.amount, cur)}</span>
                <span className="steps">
                  <button className="roundbtn soft" aria-label={'Lower ' + name + ' limit'} disabled={busy === b.id} onClick={() => bump(b.id, b.amount - 1000)}><Icon d={I.minus} size={18} sw={2.4} /></button>
                  <button className="roundbtn soft" aria-label={'Raise ' + name + ' limit'} disabled={busy === b.id} onClick={() => bump(b.id, b.amount + 1000)}><Icon d={I.plus} size={18} sw={2.4} /></button>
                </span>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}

// ================= SETTINGS =================
const csvCell = (v: string | number) => { let s = String(v); if (/^[=+\-@\t\r]/.test(s)) s = "'" + s; return '"' + s.replace(/"/g, '""') + '"'; };

export function Settings() {
  const { user, prefs, savePrefs, txs } = useData();
  const toast = useToast();
  const [del, setDel] = useState(false);
  const [pw, setPw] = useState('');
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  const save = (p: Parameters<typeof savePrefs>[0]) => savePrefs(p).catch((e) => toast((e as Error).message));
  const out = () => logout();
  function exportCsv() {
    const head = 'date,type,category,description,amount,method,note';
    const lines = txs.map((t) => [t.date, t.kind, t.category, t.title, t.amount, t.pay, t.note].map(csvCell).join(','));
    const url = URL.createObjectURL(new Blob([[head, ...lines].join('\n')], { type: 'text/csv' }));
    const a = document.createElement('a'); a.href = url; a.download = 'flowance-export.csv'; a.click(); URL.revokeObjectURL(url);
  }
  async function remove() {
    setBusy(true); setErr('');
    try { await api('/users/account', 'DELETE', { password: pw }, true); out(); } catch (e) { setErr((e as Error).message); setBusy(false); }
  }
  const Sw = ({ on, label, onClick }: { on: boolean; label: string; onClick: () => void }) => (
    <button role="switch" aria-checked={on} aria-label={label} className="sw" onClick={onClick}><span style={{ background: on ? 'var(--indigo)' : '#C9CBDD' }}><i style={{ left: on ? 23 : 3 }} /></span></button>
  );
  return (
    <div className="page narrow">
      <h1>Settings</h1>
      <div className="card row nb" style={{ gap: 14 }}>
        <div className="av soft">{initials(user.firstName, user.lastName)}</div>
        <div className="grow"><b style={{ fontSize: 16 }}>{user.firstName} {user.lastName}</b><div className="mut small" style={{ marginTop: 2 }}>{user.email}</div></div>
      </div>
      <div className="card" style={{ padding: '6px 16px' }}>
        <div className="setrow col-s"><b>Currency</b>
          <div style={{ marginTop: 10 }}><Seg label="Currency" value={prefs.currency} onChange={(c) => save({ currency: c })} items={CURRENCIES.map((c) => [c, ({ NPR: 'Rs ', USD: '$ ', EUR: '€ ' } as Record<string, string>)[c] + c] as [string, string])} /></div>
          <div className="mut small" style={{ marginTop: 6 }}>Changes how amounts are shown. Existing amounts are not converted.</div>
        </div>
        <div className="setrow between"><div><b>Budget alerts</b><div className="mut small">Warn me at 80% of a limit</div></div>
          <Sw on={prefs.notifications.budgetAlerts} label="Budget alerts" onClick={() => save({ notifications: { budgetAlerts: !prefs.notifications.budgetAlerts } })} /></div>
        <div className="setrow between" style={{ border: 0 }}><div><b>Summary reminders</b><div className="mut small">Monthly recap of income and spending</div></div>
          <Sw on={prefs.notifications.summaryReminders} label="Summary reminders" onClick={() => save({ notifications: { summaryReminders: !prefs.notifications.summaryReminders } })} /></div>
      </div>
      <div className="card" style={{ padding: '4px 16px' }}>
        <button className="link-row" onClick={exportCsv}>Export data (CSV)<Icon d={I.chev} size={18} sw={2} /></button>
        <button className="link-row" style={{ border: 0 }} onClick={() => toast('Coming soon')}>Change password<Icon d={I.chev} size={18} sw={2} /></button>
      </div>
      <button className="danger" onClick={out}>Log out</button>
      <button className="danger ghost" onClick={() => { setDel(true); setPw(''); setErr(''); }}>Delete account</button>
      {del && (
        <div className="modal" role="dialog" aria-modal="true" aria-labelledby="dtitle" onClick={() => !busy && setDel(false)}>
          <form className="dialog" onClick={(e) => e.stopPropagation()} onSubmit={(e) => { e.preventDefault(); if (pw.length >= 8) void remove(); }}>
            <h2 id="dtitle">Delete account?</h2>
            <p className="mut small">This permanently deletes your account and every transaction. Type your password to confirm.</p>
            <input type="password" autoComplete="current-password" autoFocus value={pw} onChange={(e) => setPw(e.target.value)} placeholder="Password" aria-label="Password" />
            {err && <div className="err" role="alert">{err}</div>}
            <div className="two"><button type="button" className="btn ghost" disabled={busy} onClick={() => setDel(false)}>Cancel</button>
              <button className="btn dangerfill" disabled={busy || pw.length < 8}>{busy ? 'Deleting…' : 'Delete'}</button></div>
          </form>
        </div>
      )}
    </div>
  );
}

// ================= NOTIFICATIONS =================
const nStyle = (sev: string) => sev === 'critical' ? { c: '#C2362B', t: '#FDECEA', i: I.warn } : sev === 'warning' ? { c: '#B86E00', t: '#FFF1DA', i: I.warn } : { c: '#4F4FD8', t: '#E6E7FB', i: I.insight };
export function Notifications() {
  const { notifs, markAllRead } = useData();
  const toast = useToast();
  return (
    <div className="page narrow">
      <BackHeader title="Notifications" right={<button className="lnk" onClick={() => markAllRead().catch((e) => toast((e as Error).message))}>Mark all read</button>} />
      {notifs.length === 0 && <Empty>You are all caught up.</Empty>}
      {notifs.map((n) => { const s = nStyle(n.severity); return (
        <div className="card ncard" key={n.id}>
          <div className="badge" style={{ width: 40, height: 40, flexBasis: 40, borderRadius: 13, background: s.t, color: s.c }}><Icon d={s.i} size={20} sw={1.9} /></div>
          <div className="grow"><div className="title">{n.message}</div><div className="mut small" style={{ marginTop: 6 }}>{dayLabel(n.createdAt.slice(0, 10))}</div></div>
          {!n.readAt && <span className="udot" aria-label="Unread" />}
        </div>); })}
    </div>
  );
}

// ================= ALL ACTIVITY =================
export function Activity() {
  const { txs, prefs } = useData();
  const [f, setF] = useState<'all' | 'expense' | 'income'>('all');
  const groups = useMemo(() => {
    const sorted = txs.filter((t) => f === 'all' || t.kind === f).sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0));
    const out: { day: string; net: number; items: Tx[] }[] = [];
    for (const t of sorted) {
      let g = out[out.length - 1];
      if (!g || g.day !== t.date) { g = { day: t.date, net: 0, items: [] }; out.push(g); }
      g.net += t.kind === 'income' ? t.amount : -t.amount; g.items.push(t);
    }
    return out;
  }, [txs, f]);
  return (
    <div className="page narrow">
      <BackHeader title="All activity" />
      <Seg label="Filter" value={f} onChange={setF} items={[['all', 'All'], ['expense', 'Expenses'], ['income', 'Income']]} />
      {groups.length === 0 && <Empty>Nothing here yet.</Empty>}
      {groups.map((g) => (
        <div key={g.day}>
          <div className="gh"><span>{dayLabel(g.day)}</span><span>{(g.net >= 0 ? '+' : '−') + money(Math.abs(g.net), prefs.currency)}</span></div>
          <div className="card flush">{g.items.map((t) => <TxRow key={t.kind + t.id} t={t} withDay={false} />)}</div>
        </div>
      ))}
    </div>
  );
}
