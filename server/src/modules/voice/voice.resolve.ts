import {
  adDaysInMonth,
  adToBs,
  BS_MAX_YEAR,
  BS_MIN_YEAR,
  bsDaysInMonth,
  bsToAd,
  parseIso,
  Ymd,
  ymdIso,
} from './voice.bs';
import {
  Calendar,
  RawTransaction,
  RawVoiceOutput,
  VoiceContext,
  VoiceDraft,
  VoiceResult,
} from './voice.types';

/** Pure post-processing of the (untrusted) model output into safe drafts. No I/O. See docs/decisions/phase5-voice-server.md. */
export const MAX_DRAFTS = 20;
const MAX_RAW = 60;
const MAX_AMOUNT = 1e9;
const MAX_NOTE = 200;
const MAX_NAME = 60;
export const MAX_TRANSCRIPT = 20_000;

// ---------- small sanitisers ----------

const DEVANAGARI_DIGITS = '०१२३४५६७८९';
const ARABIC_INDIC_DIGITS = '٠١٢٣٤٥٦٧٨٩';
const asciiDigits = (s: string) =>
  s.replace(/[०-९٠-٩]/g, (c) =>
    String(
      Math.max(DEVANAGARI_DIGITS.indexOf(c), ARABIC_INDIC_DIGITS.indexOf(c)),
    ),
  );

/** Strip control/format chars (incl. bidi overrides), collapse whitespace, cap by code points. */
export function cleanText(v: unknown, max: number): string | null {
  if (typeof v !== 'string') return null;
  const s = [
    ...v
      .replace(/[\p{Cc}\p{Cf}\u2028\u2029]+/gu, ' ')
      .replace(/\s+/g, ' ')
      .trim(),
  ]
    .slice(0, max)
    .join('')
    .trim();
  return s || null;
}

export function toNumber(v: unknown): number | null {
  if (typeof v === 'string') v = Number(asciiDigits(v).replace(/[,\s]/g, ''));
  return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

const toInt = (v: unknown): number | null => {
  const n = toNumber(v);
  return n !== null && Number.isInteger(n) ? n : null;
};

export function cleanAmount(v: unknown): number | null {
  const n = toNumber(v);
  if (n === null || n <= 0 || n > MAX_AMOUNT) return null;
  const r = Math.round(n * 100) / 100;
  return r > 0 ? r : null;
}

/** Case-insensitive match against the supplied list; returns the supplied spelling. */
export function matchName(v: unknown, list: string[]): string | null {
  const s = cleanText(v, MAX_NAME)?.toLowerCase();
  return s ? (list.find((x) => x.trim().toLowerCase() === s) ?? null) : null;
}

// ---------- month names ----------

const BS_MONTHS: [RegExp, number][] = [
  [/^(baisakh|baishakh|vaishakh|बैशाख|वैशाख)/, 1],
  [/^(jestha|jeth|jyestha|जेठ|ज्येष्ठ)/, 2],
  [/^(asar|ashad|asadh|असार|आषाढ)/, 3],
  [/^(shrawan|srawan|saun|sawan|साउन|श्रावण)/, 4],
  [/^(bhadra|bhadau|भदौ|भाद्र)/, 5],
  [/^(aswin|ashwin|asoj|ashoj|असोज|आश्विन)/, 6],
  [/^(kartik|kartick|कार्तिक|कात्तिक)/, 7],
  [/^(mangsir|mangshir|मंसिर|मङ्सिर|मार्ग)/, 8],
  [/^(poush|push|pous|पौष|पुष|पुस)/, 9],
  [/^(magh|माघ|माघ)/, 10],
  [/^(falgun|phalgun|fagun|फागुन|फाल्गुण)/, 11],
  [/^(chaitra|chait|चैत्र|चैत)/, 12],
];
const AD_MONTHS = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];

/** 1..12 from a number, a numeric string (any digit script) or a month name; null if unknown. */
export function parseMonth(v: unknown, cal: Calendar): number | null {
  const n = toInt(v);
  if (n !== null) return n >= 1 && n <= 12 ? n : null;
  if (typeof v !== 'string') return null;
  const s = asciiDigits(v).trim().toLowerCase();
  if (cal === 'AD') {
    const i = AD_MONTHS.findIndex((m) => s.startsWith(m));
    return i >= 0 ? i + 1 : null;
  }
  return BS_MONTHS.find(([re]) => re.test(s))?.[1] ?? null;
}

// ---------- dates ----------

export interface ResolvedDate {
  date: string; // AD ISO
  dateBs: string | null;
  guessed: boolean;
}

const addDays = (iso: string, n: number): string => {
  const { y, m, d } = parseIso(iso);
  const t = new Date(Date.UTC(y, m - 1, d + n));
  return ymdIso({
    y: t.getUTCFullYear(),
    m: t.getUTCMonth() + 1,
    d: t.getUTCDate(),
  });
};

const withBs = (date: string, guessed: boolean): ResolvedDate => {
  const bs = adToBs(parseIso(date));
  return { date, dateBs: bs ? ymdIso(bs) : null, guessed };
};

const asCalendar = (v: unknown): Calendar | null =>
  v === 'BS' || v === 'AD' ? v : null;

/** Calendar-agnostic helpers so BS and AD share one resolution routine. */
const cals = {
  AD: {
    dim: (y: number, m: number) => adDaysInMonth(y, m),
    toAd: (x: Ymd) => x,
    fromAd: (x: Ymd) => x,
    minY: 1900,
    maxY: 2200,
  },
  BS: {
    dim: bsDaysInMonth,
    toAd: bsToAd,
    fromAd: adToBs,
    minY: BS_MIN_YEAR,
    maxY: BS_MAX_YEAR,
  },
} as const;

/**
 * Resolve what was SAID about a date into an AD date (V4). `today` is the device-local date.
 * - relative words win; `same_as_previous` copies `previous` (today when there is none, flagged)
 * - day only: the most recent such day not after today; day + month: that month in the current (or, if it would be in the future, previous) year
 * - an invalid day for the month, or any future result, is clamped and flagged guessed
 */
export function resolveDate(
  raw: Pick<
    RawTransaction,
    'dateCalendar' | 'day' | 'month' | 'year' | 'relativeDate'
  >,
  today: string,
  previous: ResolvedDate | null,
  defaultCalendar: Calendar = 'BS',
): ResolvedDate {
  switch (raw.relativeDate) {
    case 'today':
      return withBs(today, false);
    case 'yesterday':
      return withBs(addDays(today, -1), false);
    case 'day_before_yesterday':
      return withBs(addDays(today, -2), false);
    case 'same_as_previous':
      return previous ? { ...previous } : withBs(today, true);
  }
  const day = toInt(raw.day);
  if (day === null || day < 1 || day > 32) return withBs(today, true);

  const stated = asCalendar(raw.dateCalendar);
  const calName: Calendar = stated ?? defaultCalendar;
  const c = cals[calName];
  const now = c.fromAd(parseIso(today));
  if (!now) return withBs(today, true); // today outside the converter's range: cannot resolve
  let guessed = !stated;

  const month = raw.month == null ? null : parseMonth(raw.month, calName);
  let year = toInt(raw.year);
  if (year !== null && year < 100) year += 2000;
  if (year !== null && (year < c.minY || year > c.maxY)) {
    year = null;
    guessed = true;
  }
  if (month === null && raw.month != null) guessed = true; // said a month we could not read

  let target: Ymd | null = null;
  if (month === null) {
    guessed = true; // month inferred
    let y = year ?? now.y;
    let m = year === null ? now.m : 12;
    for (let i = 0; i < 36 && !target; i++) {
      // walk back to the latest month that has this day and is not in the future
      const dim = c.dim(y, m);
      if (
        dim !== null &&
        day <= dim &&
        (y < now.y || m < now.m || (m === now.m && day <= now.d))
      )
        target = { y, m, d: day };
      if (--m < 1) {
        m = 12;
        y--;
      }
    }
  } else {
    let y = year ?? now.y;
    const dim0 = c.dim(y, month);
    if (
      year === null &&
      dim0 !== null &&
      ymdIso({ y, m: month, d: Math.min(day, dim0) }) > ymdIso(now)
    ) {
      y--;
      guessed = true;
    } // month names the future: it was last year
    const dim = c.dim(y, month);
    if (dim === null) return withBs(today, true);
    target = { y, m: month, d: Math.min(day, dim) };
    if (day > dim) guessed = true;
  }
  if (!target) return withBs(today, true);
  const ad = c.toAd(target);
  if (!ad) return withBs(today, true);
  const iso = ymdIso(ad);
  return iso > today ? withBs(today, true) : withBs(iso, guessed);
}

// ---------- drafts ----------

const warn = (w: string[], cond: unknown, code: string) => {
  if (cond === true && !w.includes(code)) w.push(code);
};
const KINDS = new Set(['expense', 'income', 'transfer']);

export function sanitise(raw: RawVoiceOutput, ctx: VoiceContext): VoiceResult {
  const transcript = (
    typeof raw.transcript === 'string'
      ? raw.transcript
          .replace(/[\p{Cc}\p{Cf}]+/gu, (m) => (/[\n\t]/.test(m) ? '\n' : ' '))
          .replace(/ {2,}/g, ' ')
          .trim()
      : ''
  ).slice(0, MAX_TRANSCRIPT);
  const languages = (Array.isArray(raw.languages) ? raw.languages : [])
    .filter(
      (l): l is string =>
        typeof l === 'string' && /^[a-z]{2,3}$/i.test(l.trim()),
    )
    .map((l) => l.trim().toLowerCase())
    .filter((l, i, a) => a.indexOf(l) === i)
    .slice(0, 5);
  const defaultCalendar: Calendar =
    languages.includes('ne') || languages.length === 0 ? 'BS' : 'AD';
  const warnings: string[] = [];
  warn(warnings, raw.noisy === true, 'NOISY_AUDIO');

  const items = (
    Array.isArray(raw.transactions) ? raw.transactions : []
  ).filter((t): t is RawTransaction => !!t && typeof t === 'object');
  if (items.length > MAX_RAW || raw.truncated) warnings.push('TRUNCATED');

  const drafts: VoiceDraft[] = [];
  let previous: ResolvedDate | null = null;
  for (const t of items.slice(0, MAX_RAW)) {
    // Resolved for every item, kept or not, so "same 15th" still finds a dropped neighbour's date.
    const rd = resolveDate(t, ctx.today, previous, defaultCalendar);
    previous = rd;
    const amount = cleanAmount(t.amount);
    if (amount === null) continue;

    const w: string[] = [];
    let kind = KINDS.has(t.kind as string)
      ? (t.kind as VoiceDraft['kind'])
      : 'expense';
    const account = matchName(t.account, ctx.accounts);
    let toAccount = matchName(t.toAccount, ctx.accounts);
    warn(w, !!account && t.accountGuessed === true, 'ACCOUNT_GUESSED');
    if (
      kind === 'transfer' &&
      (!account || !toAccount || account === toAccount)
    ) {
      kind = 'expense'; // a transfer needs two different known accounts; keep the money movement, let the user decide
      toAccount = null;
      w.push('ACCOUNT_GUESSED');
    }

    const list = kind === 'transfer' ? [] : ctx.categories[kind];
    const category = matchName(t.category, list);
    const rawCat = cleanText(t.category, MAX_NAME);
    const suggested =
      kind === 'transfer'
        ? null
        : (cleanText(t.suggestedNewCategory, MAX_NAME) ??
          (category ? null : rawCat));
    warn(w, !!category && t.categoryGuessed === true, 'CATEGORY_GUESSED');

    const ccy =
      typeof t.currencyMentioned === 'string'
        ? t.currencyMentioned.trim().toUpperCase()
        : '';
    const currencyMentioned =
      /^[A-Z]{3}$/.test(ccy) && ccy !== ctx.currency ? ccy : null;

    warn(w, rd.guessed, 'DATE_GUESSED');
    warn(w, t.amountUnclear === true, 'AMOUNT_UNCLEAR');
    warn(w, t.amountNotInTranscript === true, 'AMOUNT_NOT_IN_TRANSCRIPT'); // set only by voice.guard.ts
    warn(w, t.fundedByPrevious === true, 'FUNDED_BY_PREVIOUS');
    warn(w, currencyMentioned !== null, 'CURRENCY_MENTIONED');

    const conf = toNumber(t.confidence);
    drafts.push({
      ref: '',
      kind,
      amount,
      currencyMentioned,
      category,
      suggestedNewCategory:
        suggested && suggested.toLowerCase() !== category?.toLowerCase()
          ? suggested
          : null,
      account,
      toAccount: kind === 'transfer' ? toAccount : null,
      date: rd.date,
      dateText: cleanText(t.dateText, 60),
      dateCalendar: asCalendar(t.dateCalendar),
      dateBs: rd.dateBs,
      note: cleanText(t.note, MAX_NOTE),
      confidence:
        Math.min(
          t.amountNotInTranscript === true ? 0.5 : 1,
          conf === null
            ? 0.5
            : Math.round(Math.min(1, Math.max(0, conf)) * 100) / 100,
        ),
      warnings: w,
    });
  }
  if (drafts.length > MAX_DRAFTS) {
    drafts.length = MAX_DRAFTS;
    warn(warnings, true, 'TRUNCATED');
  }
  drafts.forEach((d, i) => (d.ref = `d${i + 1}`));
  if (drafts.length === 0) warnings.push('NO_TRANSACTIONS');
  return { transcript, languages, drafts, warnings };
}
