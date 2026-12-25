/**
 * Manual eval of the voice pipeline on one audio file.
 *   GEMINI_API_KEY=... npm run voice:eval -- path/to/memo.m4a [--today 2026-12-25] [--model gemini-2.5-flash]
 *   npm run voice:eval -- path/to/memo.m4a --fake        (no key, no network: canned provider output, checks wiring only)
 * Prints transcript + drafts (your own audio, your own terminal). Never prints the key.
 */
import { readFileSync } from 'fs';
import { PROVIDER_MIME, sniff } from '../src/modules/voice/voice.audio';
import { GeminiVoiceParser } from '../src/modules/voice/voice.parser';
import { sanitise } from '../src/modules/voice/voice.resolve';
import { VoiceContext, VoiceParser } from '../src/modules/voice/voice.types';

const args = process.argv.slice(2);
const flag = (n: string) => args.includes(`--${n}`);
const opt = (n: string) => (args.includes(`--${n}`) ? args[args.indexOf(`--${n}`) + 1] : undefined);
const file = args.find((a, i) => !a.startsWith('--') && !(i > 0 && args[i - 1].startsWith('--') && ['today', 'model'].includes(args[i - 1].slice(2))));

const FAKE: VoiceParser = {
  enabled: true,
  parse: async () => ({
    transcript: '१५ गते मैले ५०० रुपैयाँ साथीलाई देको थिएँ ... lend',
    languages: ['ne', 'en'],
    noisy: false,
    transactions: [{ kind: 'expense', amount: 500, category: 'lend', dateText: '१५ गते', dateCalendar: 'BS', day: 15, note: 'Gave to a friend', confidence: 0.8 }],
  }),
};

async function main() {
  if (!file) throw new Error('usage: npm run voice:eval -- <audio file> [--fake] [--today YYYY-MM-DD] [--model id]');
  const audio = readFileSync(file);
  const kind = sniff(audio);
  if (!kind) throw new Error('not a recognised audio file (magic bytes)');
  const key = process.env.GEMINI_API_KEY?.trim();
  if (!flag('fake') && !key) throw new Error('set GEMINI_API_KEY, or pass --fake');
  const parser: VoiceParser = flag('fake') ? FAKE : new GeminiVoiceParser(key!, opt('model') || process.env.VOICE_MODEL || 'gemini-2.5-flash');
  const context: VoiceContext = {
    today: opt('today') || new Date().toISOString().slice(0, 10),
    tzOffsetMinutes: 345,
    currency: 'NPR',
    uiLanguage: 'en',
    categories: { expense: ['food', 'transport', 'rent', 'lend', 'shopping', 'bills'], income: ['salary', 'gift', 'business'] },
    accounts: ['Cash', 'eSewa', 'Bank'],
  };
  const started = Date.now();
  const raw = await parser.parse({ audio, mime: PROVIDER_MIME[kind], context });
  const out = sanitise(raw, context);
  console.log(`(${kind}, ${(audio.length / 1024).toFixed(0)} KiB, ${Date.now() - started} ms, ${flag('fake') ? 'FAKE provider' : 'real provider'})`);
  console.log('\nTRANSCRIPT:\n' + out.transcript + '\n');
  console.log('LANGUAGES:', out.languages.join(', '), ' WARNINGS:', out.warnings.join(', ') || '-');
  console.table(out.drafts.map((d) => ({ ref: d.ref, kind: d.kind, amount: d.amount, category: d.category ?? `(${d.suggestedNewCategory ?? '-'})`, account: d.account, date: d.date, bs: d.dateBs, said: d.dateText, conf: d.confidence, warnings: d.warnings.join(',') })));
  console.log(JSON.stringify(out.drafts, null, 2));
}

main().catch((e) => {
  console.error('voice-eval failed:', e?.getResponse ? JSON.stringify(e.getResponse()) : (e?.message ?? e)); // provider errors are already body-free
  process.exit(1);
});
