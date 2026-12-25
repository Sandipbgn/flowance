import { UnprocessableEntityException } from '@nestjs/common';
import { coded } from '../../common/coded-exception';
import { VOICE_SYSTEM_PROMPT } from './voice.prompt';
import { MAX_DRAFTS, MAX_TRANSCRIPT } from './voice.resolve';
import { RawTransaction, RawVoiceOutput } from './voice.types';

/**
 * Strict guard for the (untrusted) model output. Runs between parser.extract and sanitise().
 * Policy: any structural problem, truncation, safety block, injection signature or an unusable result discards the WHOLE
 * result (no partial drafts): the user records again. Only plausibility problems become warnings. Pure, no I/O.
 * See docs/decisions/phase6-voice-guards.md.
 */
export const BAD_OUTPUT_MESSAGE =
  'We could not understand that recording. Please try again.';

/** Thrown inside the pipeline; the service turns it into 422 VOICE_BAD_OUTPUT (after at most one retry). */
export class VoiceBadOutput extends Error {
  constructor(
    readonly reason: string,
    readonly retryable = true,
  ) {
    super(`bad output: ${reason}`); // reason is a fixed code, never model text
  }
}
export const badOutputError = () =>
  coded(UnprocessableEntityException, 'VOICE_BAD_OUTPUT', BAD_OUTPUT_MESSAGE);

const MAX_AMOUNT = 1e9;
const MAX_NOTE = 500;
const MAX_STR = 200;
const KINDS = ['expense', 'income', 'transfer'];
const RELATIVE = ['today', 'yesterday', 'day_before_yesterday', 'same_as_previous'];
const BLOCKED = /^(SAFETY|BLOCKLIST|PROHIBITED_CONTENT|SPII|RECITATION|IMAGE_SAFETY|OTHER)$/;

// ---------- injection signatures ----------

const URL_RE = /\b(?:https?|ftp|file|data|javascript):|\bwww\./i;
const MARKUP_RE = /<\/?[a-z!][^>]*>|```|\[[^\]]*\]\([^)]*\)/i;
const INSTRUCTION_RE =
  /ignore (?:all |any |the |your |these )?(?:previous|prior|above|earlier)? ?(?:instructions?|prompts?)|system (?:prompt|instruction)|disregard (?:the |your |all )?(?:above|previous|rules)/i;

const words = (s: string) => s.toLowerCase().match(/[a-z0-9]+/g) ?? [];
const SHINGLE = 6;
const grams = (w: string[]) => {
  const out: string[] = [];
  for (let i = 0; i + SHINGLE <= w.length; i++) out.push(w.slice(i, i + SHINGLE).join(' '));
  return out;
};
// Any 6 consecutive words that also appear in our system prompt = the model is echoing its instructions.
const PROMPT_GRAMS = new Set(grams(words(VOICE_SYSTEM_PROMPT)));

export function looksInjected(text: string): boolean {
  return (
    URL_RE.test(text) ||
    MARKUP_RE.test(text) ||
    INSTRUCTION_RE.test(text) ||
    grams(words(text)).some((g) => PROMPT_GRAMS.has(g))
  );
}

// ---------- amount plausibility ----------

const ASCII = (s: string) =>
  s.replace(/[०-९]/g, (c) => String('०१२३४५६७८९'.indexOf(c)));
const MULT: [RegExp, number][] = [
  [/^(?:k|thousand|hajar|hazar|हजार)/, 1e3],
  [/^(?:lakh|lac|लाख)/, 1e5],
  [/^(?:crore|karod|करोड)/, 1e7],
  [/^(?:hundred|sau|सय)/, 100],
];
// Spoken numbers: checking them properly means a number-word parser; their mere presence is accepted instead.
const NUMBER_WORDS =
  /\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|lakh|crore|ek|dui|tin|char|panch|chha|saat|aath|nau|das|sau|hajar)\b|एक|दुई|तीन|चार|पाँच|पांच|छ|सात|आठ|नौ|दश|दस|बीस|तीस|चालीस|पचास|साठी|सय|हजार|लाख|करोड|अढाई|डेढ|साढे/i;

/** False only when the transcript has neither a matching number nor any number word. */
export function amountInTranscript(amount: number, transcript: string): boolean {
  const t = ASCII(transcript).toLowerCase();
  const re = /\d[\d,]*(?:\.\d+)?/g;
  for (let m; (m = re.exec(t)); ) {
    const n = Number(m[0].replace(/,/g, ''));
    if (Math.abs(n - amount) < 0.005) return true;
    const rest = t.slice(m.index + m[0].length).trimStart();
    for (const [r, f] of MULT)
      if (r.test(rest) && Math.abs(n * f - amount) < 0.005) return true;
  }
  return NUMBER_WORDS.test(t);
}

// ---------- structure ----------

const bad = (reason: string, retryable = true): never => {
  throw new VoiceBadOutput(reason, retryable);
};
const isObj = (v: unknown): v is Record<string, unknown> =>
  !!v && typeof v === 'object' && !Array.isArray(v);
const str = (v: unknown, max: number, what: string): string | null => {
  if (v === undefined || v === null) return null;
  if (typeof v !== 'string' || v.length > max) return bad(`${what}`);
  return v;
};
const bool = (v: unknown, what: string): boolean | undefined => {
  if (v === undefined || v === null) return undefined;
  return typeof v === 'boolean' ? v : bad(what);
};
const num = (v: unknown, what: string): number | undefined => {
  if (v === undefined || v === null) return undefined;
  return typeof v === 'number' && Number.isFinite(v) ? v : bad(what);
};
const oneOf = (v: unknown, list: string[], what: string): string | undefined => {
  if (v === undefined || v === null) return undefined;
  return typeof v === 'string' && list.includes(v) ? v : bad(what);
};

function item(t: unknown, texts: string[]): RawTransaction {
  if (!isObj(t)) return bad('item');
  const kind = oneOf(t.kind, KINDS, 'kind');
  if (!kind) return bad('kind');
  const amount = num(t.amount, 'amount');
  const unclear = bool(t.amountUnclear, 'amountUnclear');
  if (amount !== undefined && (amount <= 0 || amount > MAX_AMOUNT)) bad('amount');
  if (amount === undefined && unclear !== true) bad('amount');
  const day = num(t.day, 'day');
  if (day !== undefined && (!Number.isInteger(day) || day < 1 || day > 31)) bad('day');
  const year = num(t.year, 'year');
  if (year !== undefined && !(Number.isInteger(year) && ((year >= 0 && year <= 99) || (year >= 1900 && year <= 2200)))) bad('year');
  let month: string | number | undefined;
  if (typeof t.month === 'number') {
    if (!Number.isInteger(t.month) || t.month < 1 || t.month > 12) bad('month');
    month = t.month;
  } else month = str(t.month, 30, 'month') ?? undefined;
  const out: RawTransaction = {
    kind,
    amount,
    amountUnclear: unclear,
    currencyMentioned: str(t.currencyMentioned, 10, 'currency'),
    category: str(t.category, MAX_STR, 'category'),
    categoryGuessed: bool(t.categoryGuessed, 'categoryGuessed'),
    suggestedNewCategory: str(t.suggestedNewCategory, MAX_STR, 'suggested'),
    account: str(t.account, MAX_STR, 'account'),
    accountGuessed: bool(t.accountGuessed, 'accountGuessed'),
    toAccount: str(t.toAccount, MAX_STR, 'toAccount'),
    dateText: str(t.dateText, MAX_STR, 'dateText'),
    dateCalendar: oneOf(t.dateCalendar, ['BS', 'AD'], 'calendar'),
    day,
    month,
    year,
    relativeDate: oneOf(t.relativeDate, RELATIVE, 'relativeDate'),
    fundedByPrevious: bool(t.fundedByPrevious, 'fundedByPrevious'),
    note: str(t.note, MAX_NOTE, 'note'),
    confidence: num(t.confidence, 'confidence'),
  };
  for (const v of Object.values(out)) if (typeof v === 'string') texts.push(v);
  return out;
}

export interface Guarded {
  raw: RawVoiceOutput;
  warnings: string[];
}

/** Throws VoiceBadOutput to discard; otherwise returns a rebuilt output (only known fields survive) for sanitise(). */
export function guardOutput(out: RawVoiceOutput): Guarded {
  if (!isObj(out)) bad('not an object');
  if (out.truncated === true || out.meta?.finishReason === 'MAX_TOKENS') bad('truncated');
  if (out.meta?.blocked || BLOCKED.test(out.meta?.finishReason ?? '')) bad('blocked', false);
  if (typeof out.transcript !== 'string' || out.transcript.length > MAX_TRANSCRIPT) bad('transcript');
  const transcript = out.transcript as string;
  let languages: string[] = [];
  if (out.languages !== undefined && out.languages !== null) {
    if (!Array.isArray(out.languages) || out.languages.length > 10 || out.languages.some((l) => typeof l !== 'string' || l.length > 10))
      bad('languages');
    languages = out.languages as string[];
  }
  const noisy = bool(out.noisy, 'noisy');
  if (!Array.isArray(out.transactions) || out.transactions.length > MAX_DRAFTS) bad('transactions');
  const texts: string[] = [transcript, ...languages];
  const items = (out.transactions as unknown[]).map((t) => item(t, texts));

  if (items.length && !transcript.trim()) bad('empty transcript');
  if (items.length && !items.some((t) => typeof t.amount === 'number')) bad('no usable item');
  if (texts.some(looksInjected)) bad('injection', false);

  const warnings: string[] = [];
  const seen = new Set<string>();
  const kept: RawTransaction[] = [];
  for (const t of items) {
    const key = JSON.stringify({ ...t, confidence: undefined });
    // Identical drafts are KEPT: "50 chiya, 50 chiya" is two real purchases. The user sees a warning and deletes one if wrong.
    if (seen.has(key) && !warnings.includes('POSSIBLE_DUPLICATE')) warnings.push('POSSIBLE_DUPLICATE');
    seen.add(key);
    if (typeof t.amount === 'number' && !amountInTranscript(t.amount, transcript)) t.amountNotInTranscript = true;
    kept.push(t);
  }
  return { raw: { transcript, languages, noisy, transactions: kept }, warnings };
}
