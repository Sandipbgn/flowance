export type Kind = 'expense' | 'income' | 'transfer';
export type Calendar = 'BS' | 'AD';
export type Relative =
  | 'today'
  | 'yesterday'
  | 'day_before_yesterday'
  | 'same_as_previous';

export interface VoiceContext {
  today: string; // YYYY-MM-DD, device local date
  tzOffsetMinutes: number;
  currency: string;
  uiLanguage?: string;
  categories: { expense: string[]; income: string[] };
  accounts: string[];
}

/** What the model is asked to return (see voice.parser.ts schema). Untrusted: every field is re-validated in voice.resolve.ts. */
export interface RawTransaction {
  kind?: unknown;
  amount?: unknown;
  amountUnclear?: unknown;
  currencyMentioned?: unknown;
  category?: unknown;
  categoryGuessed?: unknown;
  suggestedNewCategory?: unknown;
  account?: unknown;
  accountGuessed?: unknown;
  toAccount?: unknown;
  dateText?: unknown;
  dateCalendar?: unknown;
  day?: unknown;
  month?: unknown;
  year?: unknown;
  relativeDate?: unknown;
  fundedByPrevious?: unknown;
  note?: unknown;
  confidence?: unknown;
  amountNotInTranscript?: boolean; // set by voice.guard.ts only (the guard rebuilds items, so a model cannot set it)
}

export interface RawVoiceOutput {
  transcript?: unknown;
  languages?: unknown;
  noisy?: unknown;
  truncated?: boolean; // set by the provider (e.g. finishReason MAX_TOKENS)
  transactions?: unknown;
  /** Provider facts (never model text), set by the parser; read by the guard and the outcome log. */
  meta?: {
    finishReason?: string;
    blocked?: boolean;
    usage?: { prompt?: number; output?: number; total?: number };
  };
}

export interface VoiceDraft {
  ref: string;
  kind: Kind;
  amount: number;
  currencyMentioned: string | null;
  category: string | null;
  suggestedNewCategory: string | null;
  account: string | null;
  toAccount: string | null;
  date: string;
  dateText: string | null;
  dateCalendar: Calendar | null;
  dateBs: string | null;
  note: string | null;
  confidence: number;
  warnings: string[];
}

export interface VoiceResult {
  transcript: string;
  languages: string[];
  drafts: VoiceDraft[];
  warnings: string[];
}

export interface ParseInput {
  audio: Buffer;
  mime: string;
  context: VoiceContext;
}

export const VOICE_PARSER = Symbol('VOICE_PARSER');

/** Swappable speech->transactions provider. */
export interface VoiceParser {
  readonly enabled: boolean;
  parse(input: ParseInput): Promise<RawVoiceOutput>;
}
