# Flowance web

Browser client for the Flowance REST API. Vite + React 18 + TypeScript, plain CSS, inline-SVG charts.

```bash
npm i
echo 'VITE_API_URL=http://localhost:3200' > .env.local   # optional, this is the default
npm run dev        # http://localhost:5173
npm run build      # type-check + production build in dist/
npm run preview    # serve dist/
```

- The API must allow your origin (`app.enableCors()` on the server).
- `VITE_API_URL` is also written into the Content-Security-Policy `connect-src` at build/dev time.
- Auth: access token kept in memory, refresh token in `sessionStorage` (cleared on log out / tab close). One shared fetch wrapper (`src/api.ts`) does a single refresh+retry on 401 and logs out if the refresh fails.
- Add form: **Continue** saves and keeps the form open (clears amount + note), **Save** saves and closes. Desktop keys: digits fill the amount, Enter = Continue, Ctrl/Cmd+Enter = Save, Esc = close.
