# Phase 5 (server): voice transactions

Implements the server side of `phase5-voice.md` (contract unchanged; see "Contract notes" for the additive bits). Code: `server/src/modules/voice/`.

## Pipeline
`JwtAuthGuard` -> `VoiceRateGuard` -> `VoiceUploadInterceptor` (multer, memory) -> `VoiceService` (type/magic/duration checks, context DTO) -> `VoiceParser` (DI token `VOICE_PARSER`) -> `sanitise()` (pure) -> drafts.

## Decisions
- **Multipart, not base64 JSON.** Base64 inflates audio by a third and forces the global JSON body parser to buffer megabytes before any check; multipart streams into multer with hard `fileSize/files/fields/parts` limits and a `Content-Length` pre-check. Own multer wrapper (not `FileInterceptor`) so every failure carries a contract code (`VOICE_TOO_LARGE`, `VOICE_BAD_AUDIO`).
- **Audio type = claimed Content-Type AND magic bytes, and they must agree.** The provider MIME is derived from the sniffed bytes, never from the client. mp4/m4a and raw AAC are treated as one family (recorders mislabel them).
- **Duration.** Parsed from headers for WAV and MP4/M4A (`mvhd`); over `VOICE_MAX_SECONDS` (+2 s slack) is `413 VOICE_TOO_LARGE`. For mp3/ogg/aac/webm/flac we rely on the byte cap (6 MiB is ~6 min at 128 kbps, so a long compressed recording can pass); the client must enforce the 180 s cap while recording (the status endpoint gives it `maxSeconds`) and the prompt keeps the model bounded anyway.
- **Throttle: 10/min and 60/hour per user**, in memory, counting every attempt (valid or not). A call costs real money (audio tokens) so it is far tighter than the global 120/min; 10/min lets a user retry after a bad take, 60/hour caps abuse at roughly one 3-minute memo per minute. The Nest throttler only supports one named limit per route here, hence a small dedicated guard. Per-process counters: with several replicas the limit multiplies (documented `ponytail:` in code).
- **No `Idempotency-Key` in the DB table (amended by `phase6-voice-guards.md`: an in-memory 2-minute cache now honours the header).** The interceptor stores the response in the DB; for this endpoint that would persist the transcript, against V3 ("audio and transcript never stored"). The endpoint has no side effects (drafts only), so a retry just repeats a provider call, and the throttle bounds the cost.
- **Body-free logs.** Only HTTP status/finish reason of the provider is logged. Unexpected provider exceptions are converted to `503 VOICE_PROVIDER_ERROR` inside the service (the global filter logs `ex.stack` for 5xx, and a stack's message could embed request data; the e2e "logs never contain..." test caught exactly this). Validation errors list property names only, never values. The request logger never reads bodies.
- **Provider call.** Node `fetch`, key only in `x-goog-api-key`, 60 s `AbortController`, `redirect:'error'`, provider bodies never returned or logged. Failures: non-2xx / blocked / empty / non-JSON -> 503, abort -> 504.
- **Schema.** Flat per-transaction object with enums for `kind`, `dateCalendar`, `relativeDate`; everything nullable except `kind`/`amount`. The model reports *what was said* (`day`, `month` as number or name, `year`, `relativeDate`), plus booleans `categoryGuessed`, `accountGuessed`, `amountUnclear`, `fundedByPrevious`, `noisy`. It never produces a date and never emits our warning codes: warnings are derived in code from those facts, so a model cannot forge or omit them wholesale. The schema is a hint; `sanitise()` re-validates every field.
- **Prompt** (`voice.prompt.ts`): audio and the context lists are declared DATA; instruction-in-audio is explicitly ignored; context is JSON-encoded in the user turn, the rules sit in `systemInstruction`.
- **Transfers** missing/unknown/identical accounts are downgraded to an expense with `ACCOUNT_GUESSED` instead of being dropped (the user still sees the amount on the review screen). Drafts without a valid amount are dropped. Invalid category/account becomes `null`; the rejected name is surfaced as `suggestedNewCategory` for categories.

## BS <-> AD: package choice
| Candidate | Notes |
|---|---|
| **`nepali-date-converter@3.4.2` (chosen, pinned)** | MIT, ~95k downloads/month, 540 KB, no runtime dependencies, no network, data BS 2000-2090 (AD 1943-2034). Month lengths come from its `dateConfigMap`. |
| `@remotemerge/nepali-date-converter@1.2.7` | MIT, ~6k/month, small; less used, same job. Not needed. |
| Own month table | Rejected (typing 90 years of month lengths from memory is the classic source of off-by-one days). |

Finding: the package's `Date`-based API reads the **host timezone** (a server in UTC+14 got BS 2083-09-11 for AD 2026-12-25). We therefore use only its *data* and convert by day counting from one anchor (BS 2000-01-01 = AD 1943-04-14). Proof (`voice.bs.spec.ts`): known pairs (BS 2081-01-01 = 2024-04-13, 2082-01-01 = 2025-04-14, 2083-01-01 = 2026-04-14), 2026-12-25 = BS 2083-09-10 both ways, month edges/year rollover, every day 2000-2090 round-trips strictly increasing, agreement with the package itself (run in Asia/Kathmandu) for the first and last day of every BS month, and identical results under four host timezones. **Range limit: BS 2000-2090 (AD ~2034).** Past that, `resolveDate` falls back to today with `DATE_GUESSED` and `dateBs:null`; the dependency needs an upgrade before 2034.

## Date resolution (V4 in code, `voice.resolve.ts`)
Relative words first; `same_as_previous` copies the previous draft's resolved date (even if that draft was dropped; none -> today, guessed). Day only -> latest month, walking back, that has the day and is not after today (Mangsir has 29 days, so "30" skips to an earlier month). Month named without year -> current year, previous year if that would be future (flagged). Explicit year honoured (2 digits = 20xx). Invalid day for the month -> clamped to month end + `DATE_GUESSED`; any date after today -> today + `DATE_GUESSED`. No calendar stated -> BS if the speech was Nepali (or unknown), else AD. `DATE_GUESSED` whenever anything was inferred (month, calendar, clamp), matching the contract example.

## Contract notes (additive, none breaking)
- Errors also carry `code` at top level (the global filter now copies a string `code` from coded exceptions; existing error bodies are unchanged otherwise).
- New 400 code `VOICE_BAD_CONTEXT` (invalid `context` field); 400 `VOICE_BAD_AUDIO` for everything wrong with the file/multipart.
- `dateBs` is filled whenever the resolved date is convertible (also for AD/relative dates), not only for BS input.
- `maxSeconds` over-length (WAV/MP4 only) is `413 VOICE_TOO_LARGE`.

## Not verified (no key available)
The real Gemini response shape was coded against the docs only. Fields relied on: request `systemInstruction`, `contents[].parts[].inlineData{mimeType,data}`, `generationConfig.{responseMimeType,responseSchema,temperature,maxOutputTokens}` (OpenAPI-subset schema with uppercase types and `nullable`/`enum`); response `candidates[0].content.parts[].text` (a JSON string), `candidates[0].finishReason` (`MAX_TOKENS`), `promptFeedback.blockReason`. Also unverified: that the default model id `gemini-2.5-flash` is still served and accepts `audio/mp4`/`audio/webm`/`audio/aac`; accuracy on the real memo (`npm run voice:eval`). Truncated output (`MAX_TOKENS`) usually breaks the JSON and so surfaces as 503, not as partial drafts.

## Amendment: default model (2026-12-25)

First live call with a real key: `gemini-2.5-flash` answered HTTP 404 ("no longer available to new users").
`/models` lists many newer ids, but with this key only `gemini-3.5-flash` accepted `generateContent` (others returned 404).
Default is now `gemini-3.5-flash` (still overridable with `VOICE_MODEL`).

Memo result (noisy Nepali + English, 91 s, ~26 s latency): all four amounts, kinds, categories (lend, food, salary) and
Bikram Sambat dates (15/15/16/17 -> AD 2026-12-01/01/02/03) correct. One miss, repeated on a second run:
"rent" (3,000 paid out of the 10,000) was heard as "ऋण" (loan) and suggested as "loan repayment". The review screen
lets the user fix it; revisit with a prompt hint or a Pro model if/when one is callable.
Latency is ~26 s, so the app's timeout/wait UI matters.

## Amendment: system prompt rewrite (2026-12-25)

The first real run heard "rent" as ऋण (loan). The prompt now: states the working order (listen, transcribe, split into events,
re-check amounts), keeps loanwords in Latin script, names look-alike traps, defines direction of money for lend/borrow/repay
verbs, lists Nepali number words (सय, हजार, लाख, डेढ, अढाई, साढे) and self-corrections, skips plans/questions, gives a small
food/rent/bills/transport vocabulary, spells out BS/AD and relative-date rules, and has no worked examples on purpose: people phrase things in many styles and examples bias the model toward one phrasing. It also avoids naming the one word that failed in our memo (no overfitting to a single sample); the look-alike rule is generic.
Schema and field names are unchanged (69 voice tests pass). Not yet measured against the real model: the free-tier
quota was exhausted. When quota is back, rerun `npm run voice:eval` on the memo and compare the rent line and amounts.
