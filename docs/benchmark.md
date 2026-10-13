# Benchmark: Whisper accuracy and latency

`DiktatBench` runs a speech engine over a labelled corpus and reports word and character error rates, hallucinations
on silence, cleanup quality, and latency. This page holds the baseline, the tuning changes and their measured
effect, and the limits of the corpus. How to run it is in the README under Development.

The corpus is **synthetic**: 86 macOS `say` clips (see [Limits](#limits)). The numbers show relative changes on this
corpus. They are not a forecast of dictation accuracy with a real microphone.

## Embedded engine vs whisper-cli

Same corpus, same models, 6 threads, 2 runs each, back to back on an Apple M1 (2026-10-13). Models are prewarmed
before timing in both, as the app does at launch. `embedded` is what the app uses; `cli` is the fallback.

| Engine | WER all | WER en / no | Latency p50 / p90 | RTF p50 / p90 | Silence hallucinated | Whole run |
|---|---|---|---|---|---|---|
| `embedded` (whisper.cpp in-process, Metal) | 7.4% | 4.3% / 11.1% | **0.52 s / 0.71 s** | 0.145 / 0.356 | 1/6 | 100 s |
| `cli` (whisper-cli per clip) | 7.7% | 4.5% / 11.4% | 0.91 s / 1.43 s | 0.271 / 0.745 | 1/6 | 171 s |

The embedded engine is about 1.7x faster at the median and 2x at p90, with the same or slightly lower error rates.
The gap is largest on long Norwegian clips (0.94 s vs 1.92 s p50). The tables below were measured with `cli`
before the embedded engine existed.

## Results

Engine `cli` (whisper-cli 1.9.5, `ggml-small-q5_1` for English, `nb-whisper-small` q5_0 for Norwegian), 6 threads,
one clip at a time. "Baseline" is the app as it was before this branch's app changes. "Tuned" is the final state of
the branch (silence gate and output rules).

| Group | Clips | Baseline WER | Tuned WER | Baseline CER | Tuned CER |
|---|---|---|---|---|---|
| All | 86 | 7.7% | 7.7% | 3.4% | 3.4% |
| English | 43 | 4.5% | 4.5% | 2.7% | 2.7% |
| Norwegian | 43 | 11.4% | 11.4% | 4.1% | 4.1% |
| normal | 36 | 6.1% | 6.1% | 3.1% | 3.1% |
| short (2–4 words) | 10 | 3.3% | 3.3% | 0.8% | 0.8% |
| long (20–40 words) | 10 | 1.5% | 1.5% | 0.7% | 0.7% |
| technical | 12 | 26.5% | 26.5% | 7.8% | 7.8% |
| &nbsp;&nbsp;English technical | 6 | 6.9% | 6.9% | 0.8% | 0.8% |
| &nbsp;&nbsp;Norwegian technical | 6 | 48.4% | 48.4% | 14.6% | 14.6% |
| filler (ASR vs. reference) | 12 | 10.0% | 10.0% | 7.5% | 7.5% |

Speech WER did not move. The changes in this branch only affect silence, output with no letters, and annotations.

| Silence clips (6) | Baseline | Tuned |
|---|---|---|
| Hallucinations (any non-empty output) | 5 / 6 (EN 2/3, NO 3/3) | 1 / 6 (EN 0/3, NO 1/3) |
| Wall time per clip, p50 | 1.78 s | 0.00 s (whisper-cli is not started) |

Baseline outputs on silence: `you`, `you`, `- - - og "kanskje".`, `.... ikke noe "bitter".`, `..`. The tuned run
still returns `.... ikke noe "bitter".` for the Norwegian noise clip (RMS 0.027, see below).

Filler cleanup, `RuleCleaner` against `cleaned_reference` (unchanged by this branch):

| Group | WER vs reference | Cleanup WER | Cleanup WER from perfect transcript |
|---|---|---|---|
| filler, all | 10.0% | 25.8% | 19.1% |
| filler, English | 9.0% | 23.4% | 14.9% |
| filler, Norwegian | 11.1% | 28.6% | 23.8% |

The last column is the ceiling for the cleanup step: even with a perfect transcript, `RuleCleaner` misses 19%.

### Latency

| Run | Latency p50 | Latency p90 | RTF p50 | RTF p90 |
|---|---|---|---|---|
| Baseline | 1.31 s | 2.01 s | 0.385 | 0.903 |
| Tuned | 0.87 s | 1.20 s | 0.239 | 0.647 |

These two runs were not interleaved, and the machine was busier during the baseline. Identical configurations varied by
about ±20% between sessions (see the thread sweep), so the difference above is mostly load, not code. The code change
that is attributable to latency is the silence gate: silence clips no longer start whisper-cli, which is the 0.00 s row.
Speech clips pay one RMS pass over the samples, which costs microseconds.

Latency is wall time around `transcribe()`: WAV write, process start, model load and inference. The app pays all of that
on every dictation, so the ~0.8 s floor on short clips is mostly per-call overhead (process start and model load), not decoding.

### Silence gate

`SilenceGate` skips transcription when RMS is below a threshold. Sensitivity on this corpus:

| Threshold (RMS) | Silence hallucinations | Speech WER | Notes |
|---|---|---|---|
| none (baseline) | 5 / 6 | 7.7% | |
| 0.02 (about -34 dBFS) | 1 / 6 | 7.7% | adopted |
| 0.03 (about -30 dBFS) | 0 / 6 | 7.7% | also catches the noise clip (0.027) |

Speech in the corpus is at least RMS 0.086. The threshold is set well below speech. 0.03 is not adopted: a dropped quiet
word is a worse failure than a stray hallucination, and this corpus gives no measure of quiet real speech. Recorder
gain is not normalized, so the threshold is in absolute RMS.

Whisper's own no-speech threshold (`-nth`) was tried on the noise clip at 0.6, 0.8 and 0.95. The output was the same,
so it was not used.

### Thread sweep

Each thread count ran on the full corpus, in several sessions. The first sweep ran 2, 4, 6 and 8 in sequence. Repeats
of 4 and 6 followed, and then an interleaved round (2, 4, 6, 2, 4, 6). Latency samples are pooled across all sessions.

| Threads | Sessions | Samples | Latency p50 | Latency p90 | RTF p50 | RTF p90 |
|---|---|---|---|---|---|---|
| 2 | 3 | 344 | 0.88 s | 1.44 s | 0.255 | 0.627 |
| 4 | 4 | 516 | 0.92 s | 1.34 s | 0.262 | 0.649 |
| 6 (default) | 4 | 516 | 1.00 s | 1.50 s | 0.275 | 0.705 |
| 8 | 1 | 172 | 1.03 s | 1.42 s | 0.285 | 0.732 |

Accuracy is identical at every thread count (7.7% WER). Two or four threads are 7–12% faster at p50 than six, and
eight is no better than six. That gap is inside the session-to-session noise: 4 beat 6 in three of four back-to-back
pairs, and 6 threads alone ranged from 0.83 s to 1.21 s at p50. The default was **not changed**. Re-run on an
idle machine before changing it.

### Vocabulary prompt

The app passes the user's dictionary as whisper's initial prompt. Two prompts were tested on the full corpus.

| Prompt | WER | Technical EN | Technical NO | normal | filler | short |
|---|---|---|---|---|---|---|
| none (baseline) | 7.7% | 6.9% | 48.4% | 6.1% | 10.0% | 3.3% |
| held-out terms (Postgres, Terraform, Jira, Figma, TypeScript, Vercel, Stripe, Linear, Diktat, Velga) | 7.7% | 6.9% | 48.4% | 6.1% | 10.8% | 3.3% |
| corpus terms (GitHub, API, Docker, Kubernetes, npm, Xcode, Info.plist, Whisper, Metal, ...) | 6.3% | 1.4% | 43.8% | 5.5% | 7.7% | 0.0% |

- The held-out list has no effect on the technical clips, since none of their terms are in it. Filler moves by 0.8 points.
- The corpus-term prompt is leaky: it contains the words the test checks. It fixes English terms it names (README,
  backend, Whisper, Metal, Info.plist). Norwegian terms mostly stay wrong (Norwegian "GitHub" becomes "geithorbier").
- It also causes a regression: "Sarah" becomes "Cera" (en/012), and the prompt changes the text the model writes for
  the noise clip.

Not adopted. A built-in technical list would be a gamble with no held-out evidence. The user's own dictionary already
covers the case that matters, and it is the way to get a name spelled right.

## Method

**Corpus.** `manifest.jsonl` plus WAVs (16 kHz, mono, 16-bit): 86 clips, 361 s. English 43, Norwegian 43. Kinds: normal,
short, long, technical, filler (with `cleaned_reference`), silence (empty reference). The corpus is not committed.

**Normalization** (`TextMetrics.words`). Lowercase; every non-letter and non-digit becomes a space; English and
Norwegian number words map to digits (`twenty three` and `tjue tre` become `23`, `two hundred` becomes `200`); a
`point` or `punkt` between two numbers is dropped (`version one point two` and `version 1.2` both become `version 1 2`).
Known limits: `halv fire` does not match `3:30`, `firehundre og fire` does not match `400`, `555-0182` does not match `5550182`.

**WER and CER.** Word-level and character-level Levenshtein distance over normalized text, over reference length.
Totals are micro-averaged: total errors over total reference units. Silence clips have no reference words and count only
toward the hallucination rate.

**Hallucination.** Any non-empty text returned by the engine for a silence clip, after the engine's own filtering.

**Cleanup.** `RuleCleaner.clean` (empty context) on the transcript, compared to `cleaned_reference`. The ceiling uses the
reference as input.

**Latency.** Wall time around `engine.transcribe` for each timed run. RTF is time over audio duration. p50 and p90 are
nearest-rank over all runs. Accuracy comes from the first run.

**Environment.** Apple Silicon Mac (8 cores: 4 performance, 4 efficiency), macOS 26.5, whisper-cli 1.9.5 from Homebrew,
Swift 6.2.4. Other apps were running, so timing varies between sessions.

## Limits

- **Synthetic speech.** `say` audio is clean and studio-like. Real dictation will have more errors. Relative changes may
  not carry over. Fillers are read literally, which is not how people hesitate.
- **One Norwegian voice** (Nora). Speaker variety is zero for Norwegian.
- **Small sample.** Technical has 12 clips, silence has 6. A few points of difference is noise, and one clip can move a
  small group by several points.
- **Silence set is small and synthetic.** The gate threshold is chosen from the six clip levels plus the speech range,
  not fitted. Real rooms and mics will differ.
- **Leaky vocabulary test.** Only the held-out prompt is an honest test of a prompt's effect.
- **Timing noise.** Identical configurations varied by about ±20% between sessions. Only interleaved comparisons say
  anything about latency, and even those are weak. The baseline vs tuned latency table is not a like-for-like A/B.
- **Normalization is approximate.** It does not handle times in words, digit grouping, or compound Norwegian numbers.

## Findings and next steps

1. **Norwegian technical terms are the largest real gap** (48% WER on 6 clips). `GitHub` becomes `geit hår`, `API-et`
   becomes `Ap etter et`, `Docker` becomes `bukker`, `Info.plist` becomes `infoplist`. Not tried: a larger Norwegian
   model, beam size (`-bs`, default 5), and a Norwegian-specific prompt format.
2. **Cleanup misses its own ceiling** (19% on perfect transcripts). Concrete misses: a four-word replacement after
   "no wait" (`two, no wait, three o'clock` keeps both), Norwegian `altså` and a lone `e` used as hesitation, and a
   Norwegian `nei` correction with no marker. A cleanup-only test on `reference` text would iterate quickly.
3. **Latency floor is model loading.** whisper-cli loads the model on every call, so short clips take about 0.8 s
   whatever their length. An in-process engine would remove most of that. Register it in `Sources/DiktatBench/main.swift`
   and rerun the same manifest.
4. **Noise still hallucinates** at RMS 0.027 (`.... ikke noe "bitter".`). Options are a higher gate (0.03, see above) or
   filtering that uses the decoder's own confidence, which the CLI does not expose.
5. **Thread count:** re-run the sweep on an idle machine. If 4 threads holds up, change the default in
   `WhisperCLIEngine.defaultThreads`.
6. **Real recordings:** record a few dozen real clips with the same manifest format and run them next to the corpus.
   This is the test that matters.

## Changes in app code

| Change | Measured effect |
|---|---|
| `SilenceGate` (RMS < 0.02 is not transcribed), used in `WhisperCLIEngine` | Silence 5/6 to 1/6 hallucinations; silence clips 1.78 s to 0.00 s; speech unchanged |
| `WhisperOutput`: output with no letters or digits is dropped; annotations with a trailing period are dropped | No corpus change. Covered by unit tests for the `(sizzling).` pattern you reported |
| `SpeechEngine`, `WhisperCLIEngine` and `WhisperCLIEngine.defaultThreads` made `public` so `DiktatBench` can use them | None (no behaviour change) |

Not adopted: a built-in technical vocabulary (see the prompt table), a thread-count change (within noise), the
0.03 gate threshold.
