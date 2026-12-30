# A live Hebrew draft: how fast each engine is

Measured on 29 December 2026 on an Apple M1 with 16 GB, macOS 27.2.1, whisper.cpp 1.9.6 and `ggml-ivrit-turbo.bin`.
**The Mac was busy** (load average 28 to 40, Blender and several builds running), so an idle Mac will be faster. The sound
was made with `say -v Carmit`: clean, made-up speech. The times say something about real calls, the accuracy says little.

## Our model, for the whole clip

One request at a time to `whisper-server`, with the same fields as `WhisperServer.listen`. Five runs of each, the server warm.

| Clip | Median | Fastest | Slowest |
| ---: | ---: | ---: | ---: |
| 2 s | 0.94 s | 0.86 s | 1.12 s |
| 5 s | 1.32 s | 1.22 s | 1.41 s |
| 10 s | 2.40 s | 2.31 s | 2.72 s |
| 15 s | 3.50 s | 3.23 s | 4.52 s |

Starting the server took 1.7 to 3.0 s. As a draft, it would run again every 2 to 3 s on the growing clip: from about 10 s of
speech one side alone would keep the server busy, and the real clips would wait behind the drafts.

## Apple's engine, live

The same sound at real-time speed into `DictationTranscriber` (`progressiveLongDictation`), three runs.

- **First word after 0.61 to 0.64 s**, the second after 0.82 to 0.86 s. The speech begins at once in the file. New words
  then come a few times a second.
- **A new engine starts in 0.01 to 0.02 s**, and in 0.4 s the first time.
- **Text that may still change has no confidence, and one time for all of it**, the start of the first word. Both come only
  with the final text, which here came only after the end of the sound.
- **Confidence in the final text:** clear Hebrew 0.83 to 0.96 a word, apart from two words at 0.38 and 0.45. English speech
  heard by the Hebrew engine: 0.03 to 0.25, and one word at 0.51. Some final words had none.
- English speech comes out mostly in Latin letters ("Good Morning Sing for"). Eight seconds of noise gave no text.

So a draft can't be judged by confidence while it matters, nor cut in the middle by time.

## Giving up a request

Closing the connection does end the work in `whisper-server`, though not at once. A 2 s clip, sent right after a 15 s one was
given up, against the same clip alone:

| Given up after | Alone | Right after |
| ---: | ---: | ---: |
| 0.1 s | 0.82, 0.85 s | 1.76, 1.87 s |
| 0.3 s | 1.02, 0.87, 0.93 s | 1.96, 1.79, 1.74 s |
| 0.5 s | 0.85, 0.99 s | 1.44, 1.47 s |

So a wasted attempt can hold up the next clip by up to about 1 s. Behind a 15 s clip that was not given up it took 4.8 to
6.0 s. Runs that gave up later than this were too noisy to use.
