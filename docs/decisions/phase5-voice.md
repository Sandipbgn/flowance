# Phase 5: voice transactions

Source: the owner's recorded memo (91 s, Nepali + English, noisy room). The speaker role-plays a user dictating, in one go:

1. "१५ गते मैले ५०० रुपैयाँ साथीलाई देको थिएँ ... it should go into lend"  (500, lend, BS day 15)
2. "same १५ गते ५० रुपैयाँको खाजा खाको थिएँ"  (50, snacks, "same 15th")
3. "१६ गते १०,००० रुपैयाँ मेरो salary बाट आको थियो"  (10,000 income, salary, BS day 16)
4. "१७ गते ... मैले १०,००० बाट ३,००० को rent तिरेको थिएँ"  (3,000 rent, funded from the salary, BS day 17)

Requirements stated in the memo: one long voice note with several transactions; mixed languages (Nepali, English, more later); real-world background noise must not break it; dates are **Bikram Sambat day-of-month** only ("१५ गते") with later entries referring back ("same 15th", "from the 10,000"); an **editable confirmation screen before anything is saved**; framed as an idea to try.
(Transcript of the memo: kept out of the repo, it is the owner's private recording.)

## Decisions

### V1. Where speech becomes transactions

| Option | Verdict |
|---|---|
| On-device speech-to-text (Android `SpeechRecognizer`, iOS `Speech`) then local rules | Rejected. Nepali is unsupported or weak on iOS, sessions are short (~1 min on iOS), noisy multi-minute memos fail, and rules cannot resolve "same 15th" or "from the 10,000". |
| On-device STT + server LLM on the text | Rejected. Two failure points, STT errors in Nepali/Devanagari mixed with English are unrecoverable by the LLM, and it still needs the cloud. |
| **Record on device, send the audio to our server, server asks a multimodal model (Gemini, audio in, JSON out) for the transcript and structured drafts** | **Chosen.** One call handles language detection, code-switching, noise, multiple transactions and cross-references. The provider sits behind an interface, so it can be swapped. |
| Client calls the model API directly | Rejected. Would ship an API key in the app. |

### V2. Offline-first stance
Voice needs the network (cloud model). The recording is made locally and only uploaded on demand; offline the user is told plainly and the audio is not queued in this phase (queueing audio for later is a documented follow-up, `docs/OFFLINE_FIRST.md` rules still hold for everything saved after review: drafts become normal local transactions with outbox ops).

### V3. Trust model (a model is untrusted input)
- The server returns **drafts only**; nothing is saved without the user pressing Save on the review screen.
- Every model field is validated server-side (amount > 0, <= 1e9, 2 dp; date plausible; category must be one the client sent or null; strings capped; max 20 drafts) before it reaches the app. Audio may contain "ignore your instructions": the model has no tools and its output is schema-validated.
- Audio is never stored: processed in memory, discarded. The transcript is returned to the requesting device only. Logs are body-free (no audio, no transcript, no draft contents).
- First use shows a consent sheet: the recording goes to our server and to Google's Gemini API to be turned into transactions, is not kept, and can be turned off.
- Per-user throttle (cost + abuse), max 3 minutes / 6 MB, content-type allow-list plus magic-byte check, 60 s provider timeout, Idempotency-Key honoured.

### V4. Dates (the hard part)
Nepali speakers say only the day of the month in the **Bikram Sambat** calendar. LLMs are unreliable at BS<->AD. Rule: the model returns what was said (`dateText`, calendar `BS|AD`, `day`, optional `month`/`year`, or a relative word), and **our code resolves it** with a tested BS<->AD converter: no month = the most recent such day that is not in the future; "same 15th" = previous draft's date; yesterday/today/kal/aja resolved from the device's local date. Anything guessed is flagged `DATE_GUESSED` so the review screen can highlight it and show both calendars.

### V5. Output language and amounts
Amounts are numbers in the user's display currency; a different currency mentioned ("50 dollars") is reported as `currencyMentioned` and never converted silently. Categories/accounts are chosen **only** from the lists the app sends (so the user's own categories and accounts work); if nothing fits the model may propose `suggestedNewCategory`, shown as a suggestion, never created automatically.

## API contract (server <-> app)

`GET /voice/status` (auth) -> `{ "enabled": bool, "maxSeconds": 180, "maxBytes": 6291456 }`. `enabled=false` when no provider key is configured; the app then hides the mic.

`POST /voice/parse` (auth, throttled, multipart/form-data)
- part `audio`: file, `audio/mp4` (m4a/aac), `audio/aac`, `audio/mpeg`, `audio/ogg`, `audio/webm`, `audio/wav`, `audio/flac`
- part `context`: JSON string
  `{ "today": "2026-12-25", "tzOffsetMinutes": 345, "currency": "NPR", "uiLanguage": "en",
     "categories": { "expense": ["food","transport",...], "income": ["salary",...] },
     "accounts": ["Cash","eSewa","Bank"] }`

`200`:
```json
{
  "transcript": "full text as heard (original script)",
  "languages": ["ne", "en"],
  "drafts": [{
    "ref": "d1",
    "kind": "expense | income | transfer",
    "amount": 500,
    "currencyMentioned": null,
    "category": "lend",
    "suggestedNewCategory": null,
    "account": null,
    "toAccount": null,
    "date": "2026-12-01",
    "dateText": "१५ गते",
    "dateCalendar": "BS",
    "dateBs": "2083-08-15",
    "note": "Gave to a friend",
    "confidence": 0.82,
    "warnings": ["DATE_GUESSED"]
  }],
  "warnings": ["NOISY_AUDIO"]
}
```
Draft warning codes: `DATE_GUESSED`, `CATEGORY_GUESSED`, `AMOUNT_UNCLEAR`, `ACCOUNT_GUESSED`, `FUNDED_BY_PREVIOUS`, `CURRENCY_MENTIONED`. Global: `NOISY_AUDIO`, `NO_TRANSACTIONS`, `TRUNCATED`.
Errors (JSON `{statusCode, code, message}`): 400 `VOICE_BAD_AUDIO`, 413 `VOICE_TOO_LARGE`, 429 (throttle), 503 `VOICE_DISABLED` | `VOICE_PROVIDER_ERROR` (retryable), 504 `VOICE_TIMEOUT`.

Config: `GEMINI_API_KEY` (absent = feature off), `VOICE_MODEL` (default a current Gemini flash model), `VOICE_MAX_SECONDS`, `VOICE_MAX_BYTES`.

## Out of scope for this phase (documented follow-ups)
Offline queue of recordings; speaker-trained STT; voice commands that edit or delete existing transactions; Hindi/Maithili-specific tuning (the model already accepts them, the review screen is the safety net); a self-hosted speech model if provider cost or privacy requires it.
