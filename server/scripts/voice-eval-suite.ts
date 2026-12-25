/**
 * Accuracy suite for the voice pipeline over a folder of your own recordings (no audio is committed: it is private).
 *   GEMINI_API_KEY=... npm run voice:suite -- ~/voice-cases [--model id] [--today YYYY-MM-DD] [--delay-ms 1500]
 *   npm run voice:suite -- ~/voice-cases --fake      (no key, no network: the "model" echoes expected.json; checks wiring only)
 *
 * Folder format: for every case a pair
 *   <name>.<m4a|wav|mp3|ogg|webm|aac|flac>   the recording
 *   <name>.expected.json                     {"today":"2026-12-25","drafts":[{"kind":"expense","amount":500,"category":"food","date":"2026-12-01"}]}
 *                                            (a bare array of drafts also works; `today` defaults to --today or the current day;
 *                                             `date` is the AD date YYYY-MM-DD; `category` and `date` are optional and only scored when present.)
 * Runs the real VoiceService (input guard, provider, retry, output guard, sanitise) and compares drafts in spoken order.
 * Output: per-field accuracy, exact-match count, rejects by error code, p50/p95 latency. Prints no transcripts.
 */
import { readdirSync, readFileSync } from 'fs';
import { join, parse } from 'path';
import { sniff } from '../src/modules/voice/voice.audio';
import { VoiceGate, VoiceIdempotency } from '../src/modules/voice/voice.gate';
import { GeminiVoiceParser } from '../src/modules/voice/voice.parser';
import { voiceClock, VoiceService } from '../src/modules/voice/voice.service';
import { VoiceParser } from '../src/modules/voice/voice.types';

const args = process.argv.slice(2);
const flag = (n: string) => args.includes(`--${n}`);
const opt = (n: string) => (flag(n) ? args[args.indexOf(`--${n}`) + 1] : undefined);
const OPTS = ['model', 'today', 'delay-ms'];
const dir = args.find((a, i) => !a.startsWith('--') && !(i > 0 && OPTS.includes(args[i - 1].slice(2))));

interface Exp {
  kind: string;
  amount: number;
  category?: string | null;
  date?: string;
}
const EXT = /\.(m4a|mp4|wav|mp3|ogg|webm|aac|flac)$/i;
const MIME: Record<string, string> = { m4a: 'audio/mp4', mp4: 'audio/mp4', wav: 'audio/wav', mp3: 'audio/mpeg', ogg: 'audio/ogg', webm: 'audio/webm', aac: 'audio/aac', flac: 'audio/flac' };
const FIELDS = ['kind', 'amount', 'category', 'date'] as const;

const pct = (a: number, b: number) => (b ? `${((100 * a) / b).toFixed(1)}%` : '-');
const quantile = (xs: number[], q: number) => (xs.length ? [...xs].sort((a, b) => a - b)[Math.min(xs.length - 1, Math.floor(q * xs.length))] : 0);

async function main() {
  if (!dir) throw new Error('usage: npm run voice:suite -- <folder> [--fake] [--model id] [--today YYYY-MM-DD] [--delay-ms n]');
  const key = process.env.GEMINI_API_KEY?.trim();
  if (!flag('fake') && !key) throw new Error('set GEMINI_API_KEY, or pass --fake');
  const cases = readdirSync(dir)
    .filter((f) => EXT.test(f))
    .sort()
    .map((f) => ({ name: parse(f).name, audio: join(dir, f), ext: parse(f).ext.slice(1).toLowerCase(), expected: join(dir, `${parse(f).name}.expected.json`) }));
  if (!cases.length) throw new Error(`no audio files in ${dir}`);

  let current: Exp[] = [];
  const fake: VoiceParser = {
    enabled: true,
    parse: async () => ({
      transcript: current.map((d) => `${d.category ?? 'item'} ${d.amount}`).join(' and '),
      languages: ['en'],
      noisy: false,
      transactions: current.map((d) => ({ kind: d.kind, amount: d.amount, category: d.category ?? null, relativeDate: 'today', confidence: 0.9 })),
    }),
  };
  const parser: VoiceParser = flag('fake') ? fake : new GeminiVoiceParser(key!, opt('model') || process.env.VOICE_MODEL || 'gemini-3.5-flash');
  const svc = new VoiceService(parser, new VoiceGate(), new VoiceIdempotency());

  const hit = Object.fromEntries(FIELDS.map((f) => [f, 0])) as Record<(typeof FIELDS)[number], number>;
  const total = { ...hit };
  const rejects: Record<string, number> = {};
  const lat: number[] = [];
  let exact = 0;
  let ran = 0;
  let countOk = 0;

  for (const c of cases) {
    let exp: { today?: string; drafts: Exp[] };
    try {
      const j = JSON.parse(readFileSync(c.expected, 'utf8'));
      exp = Array.isArray(j) ? { drafts: j } : j;
      if (!Array.isArray(exp.drafts)) throw new Error('drafts missing');
    } catch (e) {
      console.warn(`skip ${c.name}: cannot read ${parse(c.expected).base} (${(e as Error).message})`);
      continue;
    }
    current = exp.drafts;
    const audio = readFileSync(c.audio);
    if (!sniff(audio)) {
      console.warn(`skip ${c.name}: not recognised audio`);
      continue;
    }
    const today = exp.today || opt('today') || new Date().toISOString().slice(0, 10);
    voiceClock.now = () => Date.parse(`${today}T12:00:00+05:45`); // so "today" may be older than the 30-day window
    const context = JSON.stringify({
      today,
      tzOffsetMinutes: 345,
      currency: 'NPR',
      uiLanguage: 'en',
      categories: { expense: ['food', 'transport', 'rent', 'lend', 'shopping', 'bills'], income: ['salary', 'gift', 'business'] },
      accounts: ['Cash', 'eSewa', 'Bank'],
    });
    ran++;
    const t = Date.now();
    try {
      const out = await svc.parse({ buffer: audio, mimetype: MIME[c.ext] }, context);
      lat.push(Date.now() - t);
      let all = out.drafts.length === exp.drafts.length;
      if (all) countOk++;
      exp.drafts.forEach((e, i) => {
        const a = out.drafts[i] as any;
        for (const f of FIELDS) {
          if (f !== 'kind' && f !== 'amount' && e[f] === undefined) continue; // optional fields are only scored when expected
          total[f]++;
          const ok = a !== undefined && (a[f] ?? null) === (e[f] ?? null);
          if (ok) hit[f]++;
          else all = false;
        }
      });
      if (all) exact++;
    } catch (e: any) {
      lat.push(Date.now() - t);
      const code = e?.getResponse?.().code ?? 'ERROR'; // codes only: bodies/transcripts are never printed
      rejects[code] = (rejects[code] ?? 0) + 1;
    }
    if (opt('delay-ms')) await new Promise((r) => setTimeout(r, Number(opt('delay-ms'))));
  }

  console.log(`\n${ran} cases, ${flag('fake') ? 'FAKE provider' : 'real provider'}`);
  console.table(Object.fromEntries(FIELDS.map((f) => [f, { correct: hit[f], of: total[f], accuracy: pct(hit[f], total[f]) }])));
  const rejected = Object.values(rejects).reduce((a, b) => a + b, 0);
  console.log(`exact match (count + every scored field): ${exact}/${ran} (${pct(exact, ran)})   draft count right: ${countOk}/${ran - rejected}`);
  console.log(`rejects: ${rejected}/${ran} ${rejected ? JSON.stringify(rejects) : ''}   (VOICE_BAD_OUTPUT = guard discarded the result)`);
  console.log(`latency ms: p50 ${quantile(lat, 0.5)}  p95 ${quantile(lat, 0.95)}  max ${Math.max(0, ...lat)}`);
}

main().catch((e) => {
  console.error('voice-eval-suite failed:', e?.getResponse ? JSON.stringify(e.getResponse()) : (e?.message ?? e));
  process.exit(1);
});
