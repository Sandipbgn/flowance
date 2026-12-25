import { parseIso } from './voice.bs';
import {
  cleanAmount,
  cleanText,
  matchName,
  parseMonth,
  resolveDate,
  sanitise,
} from './voice.resolve';
import { VoiceContext } from './voice.types';

const TODAY = '2026-12-25'; // BS 2083-09-10 (Poush 10)
const ctx: VoiceContext = {
  today: TODAY,
  tzOffsetMinutes: 345,
  currency: 'NPR',
  uiLanguage: 'en',
  categories: {
    expense: ['Food', 'lend', 'Rent', 'Transport'],
    income: ['Salary', 'Gift'],
  },
  accounts: ['Cash', 'eSewa', 'Bank'],
};
const rd = (r: object, today = TODAY, prev = null) =>
  resolveDate(r, today, prev);

describe('resolveDate: BS', () => {
  it('day only = most recent such day not after today', () => {
    expect(rd({ dateCalendar: 'BS', day: 15 })).toEqual({
      date: '2026-12-01',
      dateBs: '2083-08-15',
      guessed: true,
    }); // Mangsir 15
    expect(rd({ dateCalendar: 'BS', day: 10 })).toMatchObject({
      date: TODAY,
      dateBs: '2083-09-10',
    }); // today itself
    expect(rd({ dateCalendar: 'BS', day: 9 })).toMatchObject({
      dateBs: '2083-09-09',
    });
    expect(rd({ dateCalendar: 'BS', day: 11 })).toMatchObject({
      dateBs: '2083-08-11',
    }); // tomorrow in BS -> last month
  });
  it('skips months that lack the day (Mangsir has 29)', () => {
    expect(rd({ dateCalendar: 'BS', day: 30 })).toMatchObject({
      dateBs: '2083-07-30',
    }); // Kartik
    expect(rd({ dateCalendar: 'BS', day: 32 })).toMatchObject({
      dateBs: '2083-03-32',
    }); // only Asar has 32 in 2083 before Poush
  });
  it('rolls back across the BS year', () => {
    expect(rd({ dateCalendar: 'BS', day: 30 }, '2026-04-20')).toMatchObject({
      dateBs: '2082-12-30',
    }); // 2083-01-07 today -> Chaitra 2082
  });
  it('explicit month (number or name, Nepali or English), year defaults to current, previous if it would be future', () => {
    expect(rd({ dateCalendar: 'BS', day: 5, month: 'Mangsir' })).toMatchObject({
      dateBs: '2083-08-05',
      guessed: false,
    });
    expect(rd({ dateCalendar: 'BS', day: 5, month: 'मंसिर' })).toMatchObject({
      dateBs: '2083-08-05',
      guessed: false,
    });
    expect(rd({ dateCalendar: 'BS', day: 5, month: 8 })).toMatchObject({
      dateBs: '2083-08-05',
    });
    expect(rd({ dateCalendar: 'BS', day: 5, month: 'Magh' })).toMatchObject({
      dateBs: '2082-10-05',
      guessed: true,
    });
  });
  it('explicit year is honoured (two digits = 20xx)', () => {
    expect(
      rd({ dateCalendar: 'BS', day: 1, month: 1, year: 2081 }),
    ).toMatchObject({
      date: '2024-04-13',
      dateBs: '2081-01-01',
      guessed: false,
    });
    expect(
      rd({ dateCalendar: 'BS', day: 1, month: 1, year: 81 }),
    ).toMatchObject({ date: '2024-04-13' });
  });
  it('invalid day for the month clamps and flags', () => {
    expect(rd({ dateCalendar: 'BS', day: 31, month: 8 })).toMatchObject({
      dateBs: '2083-08-29',
      guessed: true,
    });
  });
  it('future dates clamp to today and flag', () => {
    expect(rd({ dateCalendar: 'BS', day: 20, month: 9, year: 2083 })).toEqual({
      date: TODAY,
      dateBs: '2083-09-10',
      guessed: true,
    });
    expect(
      rd({ dateCalendar: 'BS', day: 5, month: 9, year: 2090 }),
    ).toMatchObject({ date: TODAY, guessed: true });
  });
  it('out-of-range / garbage falls back to today, guessed', () => {
    expect(rd({ dateCalendar: 'BS', day: 0 })).toMatchObject({
      date: TODAY,
      guessed: true,
    });
    expect(rd({ dateCalendar: 'BS', day: 'abc' })).toMatchObject({
      date: TODAY,
      guessed: true,
    });
    expect(rd({ dateCalendar: 'BS', day: 5, month: 'Smarch' })).toMatchObject({
      guessed: true,
    });
    expect(rd({})).toMatchObject({ date: TODAY, guessed: true });
    expect(rd({ dateCalendar: 'BS', day: 5 }, '2100-01-01')).toMatchObject({
      date: '2100-01-01',
      guessed: true,
    }); // today beyond converter range
  });
});

describe('resolveDate: AD and relative', () => {
  it('AD day only / month / year', () => {
    expect(rd({ dateCalendar: 'AD', day: 20 })).toMatchObject({
      date: '2026-12-20',
      guessed: true,
    });
    expect(rd({ dateCalendar: 'AD', day: 28 })).toMatchObject({
      date: '2026-11-28',
    });
    expect(rd({ dateCalendar: 'AD', day: 31 })).toMatchObject({
      date: '2026-10-31',
    }); // Nov has 30
    expect(rd({ dateCalendar: 'AD', day: 3, month: 'march' })).toMatchObject({
      date: '2026-03-03',
      guessed: false,
    });
    expect(rd({ dateCalendar: 'AD', day: 3, month: 'Dec' })).toMatchObject({
      date: '2026-12-03',
    });
    expect(rd({ dateCalendar: 'AD', day: 30, month: 'Dec' })).toMatchObject({
      date: '2025-12-30',
      guessed: true,
    }); // month named is in the future -> last year
    expect(
      rd({ dateCalendar: 'AD', day: 30, month: 'Dec', year: 2026 }),
    ).toMatchObject({ date: TODAY, guessed: true }); // explicit future year: clamp
    expect(
      rd({ dateCalendar: 'AD', day: 30, month: 'Feb', year: 2024 }),
    ).toMatchObject({ date: '2024-02-29', guessed: true });
    expect(
      rd({ dateCalendar: 'AD', day: 1, month: 1, year: 2024 }),
    ).toMatchObject({ date: '2024-01-01', guessed: false });
  });
  it('relative words from the device date', () => {
    expect(rd({ relativeDate: 'today' })).toMatchObject({
      date: TODAY,
      guessed: false,
    });
    expect(rd({ relativeDate: 'yesterday' })).toMatchObject({
      date: '2026-12-24',
      guessed: false,
    });
    expect(
      rd({ relativeDate: 'day_before_yesterday' }, '2026-01-01'),
    ).toMatchObject({ date: '2025-12-30' });
  });
  it('same_as_previous copies the previous resolved date; without one it is today, guessed', () => {
    const prev = rd({ dateCalendar: 'BS', day: 15 });
    expect(
      rd({ relativeDate: 'same_as_previous' }, TODAY, prev as any),
    ).toEqual(prev);
    expect(rd({ relativeDate: 'same_as_previous' })).toMatchObject({
      date: TODAY,
      guessed: true,
    });
  });
});

describe('small helpers', () => {
  it('parseMonth', () => {
    expect(parseMonth('Poush', 'BS')).toBe(9);
    expect(parseMonth('पौष', 'BS')).toBe(9);
    expect(parseMonth('९', 'BS')).toBe(9);
    expect(parseMonth('13', 'BS')).toBeNull();
    expect(parseMonth('September', 'AD')).toBe(9);
    expect(parseMonth(null, 'AD')).toBeNull();
  });
  it('cleanAmount', () => {
    expect(cleanAmount(500)).toBe(500);
    expect(cleanAmount('१०,०००')).toBe(10000);
    expect(cleanAmount(12.345)).toBe(12.35);
    for (const bad of [
      0,
      -5,
      1e9 + 1,
      NaN,
      Infinity,
      0.001,
      null,
      undefined,
      'x',
      {},
    ])
      expect(cleanAmount(bad)).toBeNull();
    expect(cleanAmount(1e9)).toBe(1e9);
  });
  it('cleanText strips control/bidi chars and caps by code points', () => {
    expect(cleanText('a\u0000b\n\tc\u202Ed', 50)).toBe('a b c d');
    expect(cleanText('😀'.repeat(10), 3)).toBe('😀😀😀');
    expect(cleanText('   ', 5)).toBeNull();
    expect(cleanText(5, 5)).toBeNull();
  });
  it('matchName returns the supplied spelling', () => {
    expect(matchName(' LEND ', ctx.categories.expense)).toBe('lend');
    expect(matchName('eSewa', ctx.accounts)).toBe('eSewa');
    expect(matchName('ESEWA', ctx.accounts)).toBe('eSewa');
    expect(matchName('Wallet', ctx.accounts)).toBeNull();
    expect(matchName(3, ctx.accounts)).toBeNull();
  });
});

const tx = (o: object = {}) => ({
  kind: 'expense',
  amount: 100,
  relativeDate: 'today',
  confidence: 0.9,
  ...o,
});
const run = (transactions: unknown, extra: object = {}) =>
  sanitise({ transcript: 't', languages: ['en'], transactions, ...extra }, ctx);

describe('sanitise', () => {
  it('drops drafts without a valid amount and numbers refs after filtering', () => {
    const r = run([
      tx({ amount: null }),
      tx({ amount: 5 }),
      tx({ amount: -1 }),
      tx({ amount: 7 }),
    ]);
    expect(r.drafts.map((d) => [d.ref, d.amount])).toEqual([
      ['d1', 5],
      ['d2', 7],
    ]);
  });
  it('NO_TRANSACTIONS; non-array / garbage items are survived', () => {
    expect(run([]).warnings).toContain('NO_TRANSACTIONS');
    expect(run('nope').drafts).toEqual([]);
    expect(run([null, 5, 'x', tx()]).drafts).toHaveLength(1);
    expect(sanitise({}, ctx).drafts).toEqual([]);
  });
  it('max 20 drafts + TRUNCATED; provider truncation flag', () => {
    const r = run(Array.from({ length: 30 }, () => tx()));
    expect(r.drafts).toHaveLength(20);
    expect(r.warnings).toContain('TRUNCATED');
    expect(run([tx()], { truncated: true }).warnings).toContain('TRUNCATED');
  });
  it('category from the matching kind list only, supplied spelling, else null + suggestion', () => {
    expect(run([tx({ category: 'FOOD' })]).drafts[0]).toMatchObject({
      category: 'Food',
      suggestedNewCategory: null,
    });
    expect(run([tx({ category: 'salary' })]).drafts[0]).toMatchObject({
      category: null,
      suggestedNewCategory: 'salary',
    }); // income cat on an expense
    expect(
      run([tx({ kind: 'income', category: 'salary' })]).drafts[0].category,
    ).toBe('Salary');
    expect(
      run([tx({ category: 'Pets', suggestedNewCategory: 'Pet care' })])
        .drafts[0],
    ).toMatchObject({ category: null, suggestedNewCategory: 'Pet care' });
    expect(
      run([tx({ category: 'Food', suggestedNewCategory: 'food' })]).drafts[0]
        .suggestedNewCategory,
    ).toBeNull();
  });
  it('CATEGORY_GUESSED / ACCOUNT_GUESSED only on a valid pick the model flagged', () => {
    expect(
      run([
        tx({
          category: 'Food',
          categoryGuessed: true,
          account: 'cash',
          accountGuessed: true,
        }),
      ]).drafts[0],
    ).toMatchObject({
      account: 'Cash',
      warnings: ['ACCOUNT_GUESSED', 'CATEGORY_GUESSED'],
    });
    expect(
      run([
        tx({
          category: 'Nope',
          categoryGuessed: true,
          account: 'Nope',
          accountGuessed: true,
        }),
      ]).drafts[0].warnings,
    ).toEqual([]);
    expect(
      run([tx({ category: 'Food', categoryGuessed: false })]).drafts[0]
        .warnings,
    ).toEqual([]);
  });
  it('transfer needs two different known accounts, else it is downgraded to an expense', () => {
    expect(
      run([
        tx({
          kind: 'transfer',
          account: 'cash',
          toAccount: 'ESEWA',
          category: 'Food',
        }),
      ]).drafts[0],
    ).toMatchObject({
      kind: 'transfer',
      account: 'Cash',
      toAccount: 'eSewa',
      category: null,
    });
    for (const o of [
      { account: 'Cash' },
      { toAccount: 'Cash' },
      { account: 'Cash', toAccount: 'cash' },
      { account: 'Cash', toAccount: 'Mars' },
    ]) {
      const d = run([tx({ kind: 'transfer', ...o })]).drafts[0];
      expect(d).toMatchObject({ kind: 'expense', toAccount: null });
      expect(d.warnings).toContain('ACCOUNT_GUESSED');
    }
    expect(
      run([tx({ kind: 'expense', toAccount: 'Cash' })]).drafts[0].toAccount,
    ).toBeNull();
  });
  it('unknown kind falls back to expense', () => {
    expect(run([tx({ kind: 'steal' })]).drafts[0].kind).toBe('expense');
  });
  it('currency mention: reported, flagged, never converted', () => {
    expect(
      run([tx({ amount: 50, currencyMentioned: 'usd' })]).drafts[0],
    ).toMatchObject({
      amount: 50,
      currencyMentioned: 'USD',
      warnings: ['CURRENCY_MENTIONED'],
    });
    expect(run([tx({ currencyMentioned: 'NPR' })]).drafts[0]).toMatchObject({
      currencyMentioned: null,
      warnings: [],
    });
    expect(
      run([tx({ currencyMentioned: 'dollars' })]).drafts[0].currencyMentioned,
    ).toBeNull();
  });
  it('note is stripped and capped; confidence clamped; transcript/languages cleaned', () => {
    const d = run([tx({ note: `a\u0000${'x'.repeat(300)}`, confidence: 7 })])
      .drafts[0];
    expect(d.note!.length).toBe(200);
    expect(d.note).not.toMatch(/\u0000/);
    expect(d.confidence).toBe(1);
    const r = sanitise(
      {
        transcript: 'हेलो\u0000 world',
        languages: ['NE', 'ne', 'en', 'english', 5, 'x'],
        transactions: [],
      },
      ctx,
    );
    expect(r.transcript).toBe('हेलो world');
    expect(r.languages).toEqual(['ne', 'en']);
  });
  it('AMOUNT_UNCLEAR, FUNDED_BY_PREVIOUS, NOISY_AUDIO pass through as flags', () => {
    const r = run([tx({ amountUnclear: true, fundedByPrevious: true })], {
      noisy: true,
    });
    expect(r.drafts[0].warnings).toEqual([
      'AMOUNT_UNCLEAR',
      'FUNDED_BY_PREVIOUS',
    ]);
    expect(r.warnings).toContain('NOISY_AUDIO');
  });
  it('same_as_previous still sees a dropped neighbour', () => {
    const r = run([
      tx({ amount: null, relativeDate: null, dateCalendar: 'BS', day: 15 }),
      tx({ relativeDate: 'same_as_previous' }),
    ]);
    expect(r.drafts[0]).toMatchObject({
      date: '2026-12-01',
      dateBs: '2083-08-15',
    });
  });
  it('no draft is ever dated in the future', () => {
    const r = run([
      tx({
        relativeDate: null,
        dateCalendar: 'BS',
        day: 25,
        month: 9,
        year: 2083,
      }),
      tx({
        relativeDate: null,
        dateCalendar: 'AD',
        day: 31,
        month: 12,
        year: 2030,
      }),
    ]);
    for (const d of r.drafts) expect(d.date <= TODAY).toBe(true);
    expect(parseIso(r.drafts[0].date).y).toBe(2026);
  });
});

describe('golden: the owner memo (V4), today 2026-12-25, device tz +05:45', () => {
  // What the provider is expected to return for the memo (Nepali + English, "same 15th", "from the 10,000").
  const memo = {
    transcript:
      '१५ गते मैले ५०० रुपैयाँ साथीलाई देको थिएँ ... it should go into lend. same १५ गते ५० रुपैयाँको खाजा खाको थिएँ. १६ गते १०,००० रुपैयाँ मेरो salary बाट आको थियो. १७ गते ... मैले १०,००० बाट ३,००० को rent तिरेको थिएँ',
    languages: ['ne', 'en'],
    noisy: true,
    transactions: [
      {
        kind: 'expense',
        amount: 500,
        category: 'lend',
        dateText: '१५ गते',
        dateCalendar: 'BS',
        day: 15,
        note: 'Gave to a friend',
        confidence: 0.85,
      },
      {
        kind: 'expense',
        amount: 50,
        category: 'food',
        categoryGuessed: true,
        dateText: 'same १५ गते',
        dateCalendar: 'BS',
        relativeDate: 'same_as_previous',
        note: 'Snacks',
        confidence: 0.8,
      },
      {
        kind: 'income',
        amount: 10000,
        category: 'salary',
        dateText: '१६ गते',
        dateCalendar: 'BS',
        day: 16,
        note: 'Salary',
        confidence: 0.9,
      },
      {
        kind: 'expense',
        amount: 3000,
        category: 'rent',
        dateText: '१७ गते',
        dateCalendar: 'BS',
        day: 17,
        fundedByPrevious: true,
        note: 'Rent, paid from the 10,000 salary',
        confidence: 0.8,
      },
    ],
  };
  it('produces 4 drafts with the right dates, categories and flags', () => {
    const r = sanitise(memo, ctx);
    expect(r.warnings).toEqual(['NOISY_AUDIO']);
    expect(r.languages).toEqual(['ne', 'en']);
    expect(
      r.drafts.map((d) => ({
        ref: d.ref,
        kind: d.kind,
        amount: d.amount,
        category: d.category,
        date: d.date,
        dateBs: d.dateBs,
        w: d.warnings,
      })),
    ).toEqual([
      {
        ref: 'd1',
        kind: 'expense',
        amount: 500,
        category: 'lend',
        date: '2026-12-01',
        dateBs: '2083-08-15',
        w: ['DATE_GUESSED'],
      },
      {
        ref: 'd2',
        kind: 'expense',
        amount: 50,
        category: 'Food',
        date: '2026-12-01',
        dateBs: '2083-08-15',
        w: ['CATEGORY_GUESSED', 'DATE_GUESSED'],
      },
      {
        ref: 'd3',
        kind: 'income',
        amount: 10000,
        category: 'Salary',
        date: '2026-12-02',
        dateBs: '2083-08-16',
        w: ['DATE_GUESSED'],
      },
      {
        ref: 'd4',
        kind: 'expense',
        amount: 3000,
        category: 'Rent',
        date: '2026-12-03',
        dateBs: '2083-08-17',
        w: ['DATE_GUESSED', 'FUNDED_BY_PREVIOUS'],
      },
    ]);
    expect(r.drafts[0]).toMatchObject({
      dateText: '१५ गते',
      dateCalendar: 'BS',
      note: 'Gave to a friend',
    });
    for (const d of r.drafts) expect(d.date <= TODAY).toBe(true);
  });
  it('without a "lend" category the draft keeps null + a suggestion', () => {
    const r = sanitise(memo, {
      ...ctx,
      categories: { ...ctx.categories, expense: ['Food', 'Rent'] },
    });
    expect(r.drafts[0]).toMatchObject({
      category: null,
      suggestedNewCategory: 'lend',
    });
  });
});
