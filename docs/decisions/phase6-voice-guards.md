# Phase 6 (server): production guards for `POST /voice/parse`

Builds on `phase5-voice-server.md`. Code: `server/src/modules/voice/` (`voice.guard.ts`, `voice.gate.ts`, `voice.outcome.ts`, `voice.audio.ts`, `voice.rate-limit.ts`, `voice.service.ts`, `voice.parser.ts`), env in `src/config/environment.config.ts`.

## Pipeline now
`JwtAuthGuard` -> `VoiceRateGuard` (min/hour/day) -> `VoiceOutcomeInterceptor` (clock + one log line) -> `VoiceUploadInterceptor` -> `VoiceService`:
input checks (type, magic bytes, declared-vs-real size, duration min/max, WAV silence) -> context DTO -> idempotency cache -> admission (breaker peek, daily budget, concurrency) -> provider call with at most one retry -> **output guard** -> `sanitise()` -> drafts.

## 1. Strict output guard (`voice.guard.ts`)
The model output is untrusted, so it is validated by hand (no new dependency) *before* the lenient `sanitise()`. Policy is all-or-nothing:

| Condition | Result | Retried? |
|---|---|---|
| not an object; transcript not a string / over 20 000; transactions not an array / over 20; item not an object; kind not in enum; amount not a finite number in (0, 1e9] unless `amountUnclear`; day not 1-31; year not 0-99 or 1900-2200; month not 1-12/name; unknown calendar or relativeDate; wrong-typed flags; strings over their bound | discard, `422 VOICE_BAD_OUTPUT` | yes, once |
| `finishReason` MAX_TOKENS / invalid JSON cut by MAX_TOKENS | discard | yes, once |
| SAFETY / blocked prompt / other non-STOP block reasons | discard | no |
| transactions present but transcript empty; every item without a usable amount; nothing left after `sanitise()` | discard | yes, once (empty transcript, unusable) |
| injection signature in transcript or any item string: URL or bare domain, markup / markdown link, "ignore previous instructions" / "system prompt", or 6 consecutive words that also occur in our system prompt (echo) | discard | no |

Message: "We could not understand that recording. Please try again." Plausibility only warns: an amount whose digits are not in the transcript and with no number word at all -> `AMOUNT_NOT_IN_TRANSCRIPT`, confidence capped at 0.5; identical drafts are collapsed (we add `POSSIBLE_DUPLICATE` to the result warnings so a genuinely repeated purchase is not lost silently). The guard rebuilds items from known fields, so a model cannot set `amountNotInTranscript` itself.

Alternatives considered:
- *Zod/ajv schema*: new dependency for ~100 lines of checks, and error messages we must not surface anyway.
- *Keep the lenient drop-bad-items behaviour*: yields partially wrong drafts the user may save without noticing; a clean "record again" is cheaper than a wrong ledger entry. `sanitise()` is kept for the rest (names, dates, category matching).
- *Second LLM as judge*: doubles cost and latency, and is itself injectable.
- *Number-word parser to verify spoken amounts*: Nepali/Hindi/English number grammar (डेढ, अढाई, साढे...) is its own project. Ceiling: a hallucinated amount is only flagged when the transcript has no number word at all or only non-matching digits; the human review screen is the backstop. Upgrade path: a parser, or check against the transcript produced by a second pass.
- *Injection signature false positives*: someone who speaks "esewa.com" or a note containing a URL is rejected. Accepted: a finance memo has no reason to contain one.

## 2. Input guard
- Minimum 0.7 s (where the duration is known: WAV and MP4) and WAV silence share one answer, `422 VOICE_SILENT` ("We could not hear anything. Please try again, closer to the microphone."): a sub-second clip holds no word, the advice is the same, and the app has one fewer code to map.
- Silence: for PCM 16-bit WAV (what the app records, 16 kHz mono) compute peak and RMS over the data chunk in-process (a loop over at most ~6 MiB). Silent if peak < 300 or RMS < 25 (of 32768; about -40 / -62 dBFS). Real speech peaks in the thousands even when quiet; a dead mic's noise floor has RMS in the tens. Both are named constants (`SILENT_PEAK`, `SILENT_RMS`), the calibration knob if real devices disagree. Non-WAV and non-PCM16 are not decoded (no ffmpeg): the model gets them and an empty transcript ends as `VOICE_BAD_OUTPUT`.
- Declared size vs bytes (`containerConsistent`): a WAV whose RIFF or data chunk claims more than was uploaded (truncated or forged), no data chunk, or an MP4 whose first box is not a plausible `ftyp` -> `400 VOICE_BAD_AUDIO`. Size 0 / 0xFFFFFFFF ("streamed") is accepted. Magic-byte + claimed-mime checks unchanged.

## 3. Idempotency without persisting private data (`VoiceIdempotency`)
In-memory only, key = `userId:Idempotency-Key` (same UUID contract as `common/idempotency`, 400 otherwise), TTL 2 min, max 500 entries (oldest evicted). The entry holds the *promise* of the result plus the SHA-256 of the audio:
same key + same hash -> cached result or the running promise (no second provider call, no budget spent); same key + different hash -> `422 IDEMPOTENCY_KEY_REUSED`. Failures are never cached (the retry must run; waiters of the failed call share its error). The DB idempotency table is deliberately not used: it stores the response body, i.e. the transcript (V3). Header absent = no caching (old clients).
Ceiling: per process, so with replicas a retry landing on another replica pays again.

## 4. Rate and cost control
- Per user: 10/min, 60/hour, **100/day** (`VOICE_RATE_PER_DAY`), every attempt counts, `429` + `Retry-After`.
- **Concurrency cap** `VOICE_MAX_CONCURRENT` (4): over it `503 VOICE_BUSY` + `Retry-After: 5` (fail fast rather than queue: the phone is waiting and holding an upload).
- **Daily budget** `VOICE_DAILY_BUDGET` (2000 requests per UTC day, replays and rejected-before-provider requests do not count): then `VOICE_BUSY` with Retry-After = time to UTC midnight. A kill-switch for a leaked token or a loop, not billing accuracy (retries are not counted).
- **Circuit breaker**: 5 consecutive provider failures (5xx, timeout, 429, 4xx, crash) open it for 60 s; open answers `503 VOICE_BUSY` immediately, no Google call; then half-open lets exactly one probe through (success closes, failure re-opens). Malformed/blocked *output* counts as the provider having answered (success). The check happens at admission (before spending budget or a slot) and again before every attempt.
- **Provider 429** (quota exhausted) -> `503 VOICE_BUSY` with Retry-After from the provider's header (1-600 s) else 60, no retry; distinct from `VOICE_PROVIDER_ERROR`. It also counts as a breaker failure, so a dead quota stops generating Google calls after 5.
- **Retry**: one automatic retry, only for malformed/truncated/empty output (not safety, not injection) and provider 5xx / network / timeout; never for 4xx or 429; 250 ms pause before retrying a provider error. Worst case is two provider attempts (a timeout twice is about 2 x 60 s: the mobile client's timeout must allow that or it should abort and rely on the idempotency key).
- Env vars are bounded integers validated at boot (`intEnv`), garbage stops the server from starting.
All counters are per process (`ponytail:` note in code): with N replicas every limit is N times larger. Move to Redis/DB then.
Alternatives: a queue with waiting (rejected: holds sockets and phones), `@nestjs/throttler` for the per-day limit (single named limit here), a breaker library such as opossum (a dependency for ~25 lines with a fake-clock-testable state machine).

## 5. Observability (no PII)
One line per request that passes the auth/rate guards: `voice.outcome {"outcome","ms","bytes","seconds","model","retries","drafts","warnings":[codes],"tokens":{prompt,output,total},"user":"<12 hex of sha256>","rid"}`. `outcome` is `ok`, `replayed`, or the error code (`VOICE_SILENT`, `VOICE_BAD_OUTPUT`, `VOICE_BUSY`, `HTTP_413`...). Rate-limited requests log `RATE_LIMITED` from the guard. Never logged: audio, transcript, notes, context, provider bodies, email, raw user id (the e2e and unit tests assert none of that text appears). `VoiceMetrics` keeps counters by outcome, a retry counter and a latency histogram (<=0.5/1/2/5/10/20/60 s, +Inf); a `voice.metrics` snapshot is logged every 100 requests. **No endpoint exposes it**: `/health` is public and `/voice/status` is available to every logged-in user, and there is no admin role to protect a metrics route. Add one when an admin role exists.

## 6. Eval suite
`npm run voice:suite -- <folder> [--fake]` (`scripts/voice-eval-suite.ts`) runs the real `VoiceService` (so input guard, retry and output guard are in the measurement) over `<name>.<audio ext>` + `<name>.expected.json` pairs and prints per-field accuracy (kind, amount, category, date), exact matches, rejects by code, p50/p95. Folder format is in `server/README.md` and the script header. No audio is committed. `--fake` makes the "model" echo expected.json: it proves wiring, not accuracy.

## Contract additions for the mobile app
Error codes: `VOICE_BAD_OUTPUT` (422, retryable), `VOICE_SILENT` (422), `VOICE_BUSY` (503, `Retry-After` header and `retryAfter` seconds in the body), `IDEMPOTENCY_KEY_REUSED` (422). Existing 429 now also fires per day. New result warnings: `AMOUNT_NOT_IN_TRANSCRIPT`, `POSSIBLE_DUPLICATE`. `VOICE_PROVIDER_ERROR` / `VOICE_TIMEOUT` unchanged (a provider 429 is no longer one of them).

## Not verified
No call to the real Gemini API was made (quota exhausted, key private): the 429 mapping, `Retry-After`, `usageMetadata`, `finishReason` and `promptFeedback` handling are coded and unit-tested against the documented response shape with fakes. Thresholds (silence, injection signatures, breaker numbers) are reasoned defaults, not calibrated on real recordings; run the suite on real notes before trusting the false-reject rate of the guard.

## Review changes after the agent run (2026-12-25)
- Identical drafts are no longer collapsed (data loss for "50 chiya, 50 chiya"); they stay and carry `POSSIBLE_DUPLICATE`.
- Timeouts are no longer retried (a retry doubled the worst case to ~2 minutes); only provider 5xx and malformed output retry once.
- The output guard no longer rejects bare domains such as `esewa.com` (a real account/merchant name); URLs with a scheme or `www.`, markup and instruction-like text are still rejected.
