import { useEffect, useState } from 'react';
import { BrowserRouter, NavLink, Navigate, Outlet, Route, Routes } from 'react-router-dom';
import { AddForm } from './Add';
import { Login } from './Auth';
import { Activity, BudgetPage, Home, Insight, Notifications, Settings } from './screens';
import { api, hasSession, refresh, setLogoutHandler, type User } from './api';
import { DataProvider, useData } from './store';
import { AddC, I, Icon, ToastProvider } from './ui';

const NAV: [string, string, string][] = [['/', 'Home', I.home], ['/insight', 'Insight', I.insight], ['/budget', 'Budget', I.budget], ['/settings', 'Settings', I.settings]];
const SIDE: [string, string, string][] = [NAV[0], NAV[1], NAV[2], ['/activity', 'Activity', I.list], ['/notifications', 'Notifications', I.bell], NAV[3]];

function Shell() {
  const { loading, error, reload, notifs } = useData();
  const [adding, setAdding] = useState(false);
  const unread = notifs.some((n) => !n.readAt);
  const open = () => setAdding(true);
  const link = ([to, label, d]: [string, string, string]) => (
    <NavLink key={to} to={to} end={to === '/'} aria-label={label} className={({ isActive }) => 'nav' + (isActive ? ' on' : '')}><Icon d={d} size={24} sw={1.9} /><span>{label}</span>{to === '/notifications' && unread && <i className="dot" />}</NavLink>
  );
  return (
    <AddC.Provider value={open}>
      <div className="shell">
        <aside className="side">
          <div className="logo">Flowance</div>
          <button className="btn save addbtn" onClick={open}><Icon d={I.plus} size={20} sw={2.4} /> Add transaction</button>
          {SIDE.map(link)}
        </aside>
        <main className="main">
          {loading ? <div className="center mut">Loading…</div> : error ? (
            <div className="center"><p>{error}</p><button className="btn next" onClick={() => void reload()}>Try again</button></div>
          ) : <Outlet />}
        </main>
        <nav className="tabs" aria-label="Main">
          {link(NAV[0])}{link(NAV[1])}<span />{link(NAV[2])}{link(NAV[3])}
        </nav>
        <button className="fab" aria-label="Add transaction" onClick={open}><Icon d={I.plus} size={28} sw={2.4} /></button>
      </div>
      {adding && <AddForm onClose={() => setAdding(false)} />}
    </AddC.Provider>
  );
}

export default function App() {
  const [user, setUser] = useState<User | null | undefined>(undefined);
  useEffect(() => {
    setLogoutHandler(() => setUser(null));
    (async () => {
      if (!hasSession() || !(await refresh())) return setUser(null);
      try {
        const p = await api<User>('/users/profile');
        setUser({ id: p.id, email: p.email, firstName: p.firstName, lastName: p.lastName });
      } catch { setUser(null); }
    })();
  }, []);
  if (user === undefined) return <div className="center mut" style={{ minHeight: '100vh' }}>Loading…</div>;
  return (
    <BrowserRouter>
      <ToastProvider>
        {!user ? (
          <Routes><Route path="*" element={<Login onAuth={setUser} />} /></Routes>
        ) : (
          <DataProvider user={user}>
            <Routes>
              <Route element={<Shell />}>
                <Route index element={<Home />} />
                <Route path="insight" element={<Insight />} />
                <Route path="budget" element={<BudgetPage />} />
                <Route path="settings" element={<Settings />} />
                <Route path="notifications" element={<Notifications />} />
                <Route path="activity" element={<Activity />} />
                <Route path="*" element={<Navigate to="/" replace />} />
              </Route>
            </Routes>
          </DataProvider>
        )}
      </ToastProvider>
    </BrowserRouter>
  );
}
