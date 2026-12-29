# Voice benchmarks

Measured on December 29, 2026, with recorded questions and no microphone.

| Local mode, 6 runs each | Answer median | Answer worst | Stop median | Stop worst |
|---|---|---|---|---|
| `gemma4:e4b-mlx` | 831 ms | 1133 ms | 145 ms | 240 ms |
| `qwen3.6:35b-a3b-mxfp8` | 881 ms | 1211 ms | 150 ms | 190 ms |

| Gemini mode, 3 runs | Answer median | Answer worst | Stop median | Stop worst |
|---|---|---|---|---|
| `gemini-live-duplex-1`, voice `Fola`, `instant` | 1113 ms | 1372 ms | 130 ms | 190 ms |

The Gemini run was stopped by hand after 3 of 6 runs, so its numbers are early. It ran in the morning,
and the load on the Mac was not recorded.

- **Answer:** from the end of the question to the first sound of the reply.
- **Stop:** from the first sound of the interruption to silence.
- **Load, local runs:** another program kept the GPU at 98 to 100% the whole time, so an idle Mac should be faster.
  Load average was about 3.5.
- **Mac:** Apple M5 Max, 128 GB, macOS 27.2. Voice `alba`.
- The answer waits up to 0.5 seconds longer when the question does not sound finished.
- The numbers leave out the delay of a real microphone, speaker and echo cancellation.

To repeat: `BloodVoice bench 6`, or `BloodVoice --mode gemini bench 6`. Both play the same files from
`Sources/BloodVoice/Recordings`. To test the Gemini code without a key, start `Tests/fake_gemini.py`
and set `BLOOD_VOICE_TEST_SERVER=8799`.

## Speech that was meant for it (December 29, 2026)

Typed sentences, `gemma4:e4b-mlx`, three runs with the same result. No microphone and no real background noise.

| Check | Result |
|---|---|
| Questions and requests that it answered | 31 of 31 |
| Speech for other people, pets or from a video that it ignored | 32 of 32 |
| Calculator sums, most with a correction, pressed correctly | 10 of 11, and nothing was pressed for the last one |

A correction adds about 0.1 seconds. Local speed was measured again after this change: answer median 726 ms, worst
881 ms, stop median 147 ms, worst 240 ms (6 runs). Earlier runs that morning had a median near 590 ms.

In the real Calculator, presses ended about 1 ms after `stop` was sent, with 13 to 16 of 200 done after 0.1 seconds.
Repeat it with `BLOOD_VOICE_MODEL=gemma4:e4b-mlx swift test --build-system native`, and add `BLOOD_VOICE_REAL=1`
to press in the real Calculator.
