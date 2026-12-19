import { useEffect, useRef, useState } from 'react';
import { addDays, cap, currencySymbol, dayLabel, look, money, NOTE_MAX, pressKey, today, type Kind } from './lib';
import { useData } from './store';
import { I, Icon, useToast } from './ui';

// One-screen add form. Continue = save + keep open (clears amount+note). Save = save + close.
export function AddForm({ onClose }: { onClose: () => void }) {
  const { expCats, incCats, pays, prefs, addTx } = useData();
  const toast = useToast();
  const cur = prefs.currency;
  const [kind, setKind] = useState<Kind>('expense');
  const [amount, setAmount] = useState('0');
  const [cat, setCat] = useState('');
  const [pay, setPay] = useState('');
  const [date, setDate] = useState(today());
  const [note, setNote] = useState('');
  const [added, setAdded] = useState(0);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const box = useRef<HTMLDivElement>(null);

  const cats = kind === 'income' ? incCats : expCats;
  const catSel = cats.includes(cat) ? cat : cats[0] ?? '';
  const amt = Math.round((parseFloat(amount) || 0) * 100) / 100;
  const can = amt > 0 && !!catSel && !busy;

  async function submit(close: boolean) {
    if (!can) return;
    setBusy(true); setErr('');
    try {
      await addTx({ kind, amount: amt, category: catSel, date, pay, note: note.slice(0, NOTE_MAX) });
      toast((kind === 'income' ? 'Income' : 'Expense') + ' saved: ' + money(amt, cur) + (close ? '' : '. Add the next one.'));
      if (close) { onClose(); return; }
      setAmount('0'); setNote(''); setAdded((n) => n + 1);
    } catch (e) { setErr((e as Error).message); }
    finally { setBusy(false); }
  }

  // Desktop keyboard. Handler reads the latest render through a ref.
  const latest = useRef({ submit, onClose });
  latest.current = { submit, onClose };
  useEffect(() => {
    box.current?.focus();
    const h = (e: KeyboardEvent) => {
      const el = e.target as HTMLElement, typing = /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName);
      if (e.key === 'Escape') { e.preventDefault(); latest.current.onClose(); }
      else if (e.key === 'Enter') {
        if (el.tagName === 'BUTTON' && !(e.ctrlKey || e.metaKey)) return; // let a focused button act
        e.preventDefault(); void latest.current.submit(e.ctrlKey || e.metaKey);
      } else if (!typing && !e.ctrlKey && !e.metaKey && !e.altKey) {
        if (/^[0-9.]$/.test(e.key)) { e.preventDefault(); setAmount((a) => pressKey(a, e.key)); }
        else if (e.key === 'Backspace') { e.preventDefault(); setAmount((a) => pressKey(a, 'b')); }
      }
    };
    window.addEventListener('keydown', h);
    return () => window.removeEventListener('keydown', h);
  }, []);

  const days = [today(), addDays(today(), -1), addDays(today(), -2)];
  const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', 'b'];
  return (
    <div className="scrim" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="drawer" role="dialog" aria-modal="true" aria-label="Add transaction" tabIndex={-1} ref={box}>
        <div className="ahead">
          <div className="between">
            <button className="roundbtn glass" aria-label="Close" onClick={onClose}><Icon d={I.back} /></button>
            <div className="kind">
              {(['expense', 'income'] as Kind[]).map((k) => (
                <button key={k} aria-pressed={kind === k} className={kind === k ? 'on' : ''} onClick={() => { setKind(k); setCat(''); }}>{cap(k)}</button>
              ))}
            </div>
            <div className="cnt">{added > 0 && <span className="pill glass" role="status">{added} added</span>}</div>
          </div>
          <div className="acap">{kind === 'income' ? 'Income amount' : 'Expense amount'}</div>
          <div className="anum" aria-live="polite">{currencySymbol(cur)}{currencySymbol(cur).length > 1 ? ' ' : ''}{amount}</div>
          <div className="acap sm">{dayLabel(date)}</div>
        </div>

        <div className="abody">
          <div><div className="lab">Category</div>
            <div className="cgrid">
              {cats.map((c) => { const l = look(c); return (
                <button key={c} aria-pressed={catSel === c} className={'chip cat' + (catSel === c ? ' on' : '')} onClick={() => setCat(c)}>
                  <span className="badge" style={{ width: 38, height: 38, flexBasis: 38, borderRadius: 12, background: l.tint, color: l.color }}><Icon d={l.icon} size={21} /></span>{cap(c)}
                </button>); })}
            </div>
          </div>
          <div><div className="lab">Date</div>
            <div className="chips">
              {days.map((d, i) => <button key={d} aria-pressed={date === d} className={'chip' + (date === d ? ' on' : '')} onClick={() => setDate(d)}>{i === 2 ? dayLabel(d) : i ? 'Yesterday' : 'Today'}</button>)}
              <input type="date" className="chip dateinp" aria-label="Pick another date" max={today()} value={date} onChange={(e) => e.target.value && e.target.value <= today() && setDate(e.target.value)} />
            </div>
          </div>
          <div><div className="lab">{kind === 'income' ? 'Received via' : 'Paid with'}</div>
            <div className="chips wrap">
              {pays.map((p) => <button key={p} aria-pressed={pay === p} className={'chip' + (pay === p ? ' on' : '')} onClick={() => setPay(pay === p ? '' : p)}>{cap(p)}</button>)}
            </div>
          </div>
          <div><label className="lab" htmlFor="note">Note</label>
            <input id="note" className="field" type="text" maxLength={NOTE_MAX} value={note} onChange={(e) => setNote(e.target.value)} placeholder={kind === 'income' ? 'e.g. Monthly salary' : 'e.g. Lunch with team'} autoComplete="off" />
          </div>
          {err && <div className="err" role="alert">{err}</div>}
        </div>

        <div className="afoot">
          <div className="keys">
            {keys.map((k) => <button key={k} aria-label={k === 'b' ? 'Delete' : k === '.' ? 'Decimal point' : k} onClick={() => setAmount((a) => pressKey(a, k))}>{k === 'b' ? <Icon d={I.del} size={24} sw={2} /> : k}</button>)}
          </div>
          <div className="two">
            <button className="btn next" disabled={!can} onClick={() => void submit(false)}>Continue</button>
            <button className="btn save" disabled={!can} onClick={() => void submit(true)}>Save</button>
          </div>
          <div className="hint">Continue saves this one and keeps the form open for the next.<span className="desk-only"> Enter = Continue · Ctrl/⌘+Enter = Save · Esc = close</span></div>
        </div>
      </div>
    </div>
  );
}
