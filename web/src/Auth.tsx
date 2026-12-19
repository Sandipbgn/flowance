import { useState, type FormEvent } from 'react';
import { login, register, type User } from './api';

export function Login({ onAuth }: { onAuth: (u: User) => void }) {
  const [mode, setMode] = useState<'in' | 'up'>('in');
  const [f, setF] = useState({ email: '', password: '', firstName: '', lastName: '' });
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement>) => setF({ ...f, [k]: e.target.value });
  async function go(e: FormEvent) {
    e.preventDefault(); setErr(''); setBusy(true);
    try {
      const email = f.email.trim();
      onAuth(mode === 'in' ? await login(email, f.password) : await register({ email, password: f.password, firstName: f.firstName.trim(), lastName: f.lastName.trim() }));
    } catch (x) { setErr((x as Error).message); setBusy(false); }
  }
  return (
    <div className="authwrap">
      <form className="authcard" onSubmit={go}>
        <div className="logo">Flowance</div>
        <p className="mut">{mode === 'in' ? 'Welcome back. Log in to see your money.' : 'Create your account.'}</p>
        {mode === 'up' && (
          <div className="two">
            <input className="field" placeholder="First name" aria-label="First name" required maxLength={50} autoComplete="given-name" value={f.firstName} onChange={set('firstName')} />
            <input className="field" placeholder="Last name" aria-label="Last name" required maxLength={50} autoComplete="family-name" value={f.lastName} onChange={set('lastName')} />
          </div>
        )}
        <input className="field" type="email" placeholder="Email" aria-label="Email" required maxLength={254} autoComplete="email" value={f.email} onChange={set('email')} />
        <input className="field" type="password" placeholder="Password (8+ characters)" aria-label="Password" required minLength={8} maxLength={128} autoComplete={mode === 'in' ? 'current-password' : 'new-password'} value={f.password} onChange={set('password')} />
        {err && <div className="err" role="alert">{err}</div>}
        <button className="btn save" disabled={busy}>{busy ? 'Please wait…' : mode === 'in' ? 'Log in' : 'Sign up'}</button>
        <button type="button" className="lnk" onClick={() => { setMode(mode === 'in' ? 'up' : 'in'); setErr(''); }}>{mode === 'in' ? 'New here? Create an account' : 'Have an account? Log in'}</button>
      </form>
    </div>
  );
}
