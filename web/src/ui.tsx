import { createContext, useCallback, useContext, useRef, useState, type ReactNode } from 'react';
import { useNavigate } from 'react-router-dom';
import { cap, dayLabel, look, money, type Tx } from './lib';
import { useData } from './store';

export function Icon({ d, size = 22, sw = 1.8 }: { d: string; size?: number; sw?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={sw} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={d} /></svg>
  );
}
export const I = {
  home: 'M4 11l8-7 8 7v9a1 1 0 0 1-1 1h-4v-6H9v6H5a1 1 0 0 1-1-1z',
  insight: 'M4 19V5 M4 19h16 M8 15l3-4 3 2 4-6',
  budget: 'M4 7a2 2 0 0 1 2-2h12v4 M4 7v10a2 2 0 0 0 2 2h14V9H6a2 2 0 0 1-2-2z M16 14h.01',
  settings: 'M4 8h9 M17 8h3 M4 16h3 M11 16h9 M15 6v4 M7 14v4',
  bell: 'M6 16V11a6 6 0 0 1 12 0v5l2 2H4z M10 20a2 2 0 0 0 4 0',
  list: 'M8 6h12 M8 12h12 M8 18h12 M4 6h.01 M4 12h.01 M4 18h.01',
  plus: 'M12 5v14 M5 12h14', minus: 'M5 12h14', back: 'M15 5l-7 7 7 7', chev: 'M9 5l7 7-7 7', down: 'M6 9l6 6 6-6',
  warn: 'M12 8v5 M12 16.5h.01 M10.3 4.2L2.6 18a2 2 0 0 0 1.7 3h15.4a2 2 0 0 0 1.7-3L13.7 4.2a2 2 0 0 0-3.4 0z',
  del: 'M21 5H9l-6 7 6 7h12z M14 10l4 4 M18 10l-4 4',
  info: 'M12 8h.01 M11 12h1v5h1 M3 12a9 9 0 1 0 18 0 9 9 0 0 0-18 0',
};

// ---- toast ----
const ToastC = createContext<(m: string) => void>(() => {});
export const useToast = () => useContext(ToastC);
export function ToastProvider({ children }: { children: ReactNode }) {
  const [msg, setMsg] = useState('');
  const t = useRef<number>();
  const show = useCallback((m: string) => { setMsg(m); window.clearTimeout(t.current); t.current = window.setTimeout(() => setMsg(''), 2600); }, []);
  return (<ToastC.Provider value={show}>{children}{msg && <div className="toast" role="status">{msg}</div>}</ToastC.Provider>);
}

// ---- add-form opener ----
export const AddC = createContext<() => void>(() => {});
export const useAdd = () => useContext(AddC);

export function Seg<T extends string>({ items, value, onChange, label }: { items: [T, string][]; value: T; onChange: (v: T) => void; label: string }) {
  return (
    <div className="seg" role="group" aria-label={label} style={{ gridTemplateColumns: `repeat(${items.length},minmax(0,1fr))` }}>
      {items.map(([k, l]) => (
        <button key={k} aria-pressed={value === k} className={value === k ? 'on' : ''} onClick={() => onChange(k)}>{l}</button>
      ))}
    </div>
  );
}

export function CatBadge({ cat, size = 42 }: { cat: string; size?: number }) {
  const l = look(cat);
  return (<div className="badge" style={{ width: size, height: size, flexBasis: size, background: l.tint, color: l.color, borderRadius: size * 0.31 }}><Icon d={l.icon} size={size * 0.52} /></div>);
}

export function TxRow({ t, withDay = true }: { t: Tx; withDay?: boolean }) {
  const { prefs } = useData();
  const inc = t.kind === 'income';
  const sub = [cap(t.category), t.pay && cap(t.pay), withDay && dayLabel(t.date)].filter(Boolean).join(' • ');
  return (
    <div className="row">
      <CatBadge cat={t.category} />
      <div className="grow"><div className="ell title">{t.title}</div><div className="sub">{sub}</div></div>
      <div className="amt" style={{ color: inc ? 'var(--inc)' : 'var(--ink)' }}>{(inc ? '+' : '−') + money(t.amount, prefs.currency)}</div>
    </div>
  );
}

export function BackHeader({ title, right }: { title: string; right?: ReactNode }) {
  const nav = useNavigate();
  return (
    <div className="bh">
      <button className="roundbtn mobile-only" aria-label="Back" onClick={() => nav(-1)}><Icon d={I.back} /></button>
      <h1 className="grow">{title}</h1>{right}
    </div>
  );
}

export function Empty({ children }: { children: ReactNode }) { return <div className="empty">{children}</div>; }
