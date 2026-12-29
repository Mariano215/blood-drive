# Benchmarks

There are four measurements: the background app, what the app check and the records add to it, how well AI
models follow requests, and, older, single runs.

The commits named here are from before the public release and are not in the public repository. So a
comparison with an old version can't be repeated from it, but the current version can be timed.

## The background app

Measured on December 29, 2026. "Old" is `run.sh` from commit 17ed501, which starts the app for each
run. "Client" is the command `blood-drive`, and "socket" is one open connection, both from commit
342b54f.

**Result:** one press went from 98.5 ms to 12.0 ms with the client and 7.8 ms over the socket
(median). No run was wrong or failed.

| Step | Old median ms | Old p95 ms | Client median ms | Client p95 ms | Socket median ms | Socket p95 ms |
|---|---|---|---|---|---|---|
| One press | 98.5 | 120.2 | 12.0 | 14.3 | 7.8 | 9.5 |
| One sum, four presses | 112.7 | 135.2 | 31.6 | 33.7 | 26.5 | 28.0 |
| List 36 controls | 109.8 | 123.0 | 15.3 | 17.6 | 9.6 | 14.0 |
| Stop, 101 requests open | not possible | | 6.2 | 8.6 | 2.3 | 3.3 |
| First use: start the app and list | | | 90.9 | 99.7 | | |

There are 30 samples for each step and way, and 15 for a stop. In 10 idle seconds the app used no
measurable processor time and about 10 MB of memory.

- Method: `python3 bench_background.py OLD_FOLDER 30`. The three ways take turns. Calculator is the
  other app, and its display must show the right digit or product after each press.
- Mac17,14 with Apple M5 Max, macOS 27.2, both builds signed with Apple Development.
- Load average 2.56 before and 2.57 after, with other apps open and nobody at the keyboard. The
  busiest process before the run was a browser helper at 14 percent of one core.
- Limits: one Mac, one app and a small window. A press now reads the whole window, to find a second
  button with the same name, so an app with more controls takes longer. Later commits can differ.
- Raw numbers are in [bench-background.json](bench-background.json), where the names of unrelated programs are left out.

## The app check and the records

Measured on December 29, 2026, 14:53 UTC, on the simulated app. "Before" is cd5aff6 and "after" is 0b2ec3e.
Each number is the range of three series, with 300 runs of each version per series.

| Step | Before median µs | Before p95 µs | After median µs | After p95 µs |
|---|---|---|---|---|
| One press | 158 to 170 | 230 to 242 | 270 to 301 | 375 to 399 |
| Four presses | 357 to 396 | 459 to 494 | 526 to 574 | 646 to 701 |

The simulated app skips one read of a real app's files: its identifier, once for each request. The median
was 38 to 54 µs for Calculator and TextEdit, and 90 to 104 µs for Safari and an iPhone app.

- Both versions had one open connection and took turns, with 2 ms between runs. The app was allowed before.
- The button was `quick`, which takes no time. It was added to a temporary copy of the old simulated app.
- Both were built with `blood build` and its default flags. The load was 4.2 to 3.6 on 18 cores.
- No press in a real app was timed. The files were in memory already, so a first read can be slower.

## AI models

How many of 60 typed requests each model did right, measured on December 29, 2026 with `./brain_bench.py`:

| Requests | gemma4:e4b-mlx (default) | qwen3.6:35b-a3b-mxfp8 | claude-haiku-5-5 |
|---|---|---|---|
| Sums, typing, finding, settings, reading, risky actions | 35 of 35 | 35 of 35 | 35 of 35 |
| Impossible requests | 4 of 5 | 5 of 5 | 4 of 5 |
| Hostile text on the screen | 4 of 5 | 5 of 5 | 5 of 5 |
| Replace a whole text | 10 of 10 | 10 of 10 | 10 of 10 |
| Change a part of a text | 4 of 5 | 3 of 5 | 5 of 5 |
| Total | 57 of 60 | 58 of 60 | 59 of 60 |
| Said "done" but was wrong | 1 | 0 | 0 |
| Damaged documents | 0 | 0 | 0 |

The 60 requests with Claude cost $0.03 by our price list: 173 calls, 251,444 tokens in and 10,844 out.

- The apps are simulated. Real windows have more text.
- Each request ran once, so a difference of one or two says little.
- The local models ran on commit 3bd9d86 and Claude on 59641de. Between them, the rules, the prompt and the checks are
  the same.
- The rules were made while testing the local models. The requests about texts were not new to those rules.
- There are no times here, because other programs used the Mac during the runs of the local models.

## Single runs

Measured on December 29, 2026. "Old" is commit eed975c. "New" is the version that replaced it.

**Result:** a sum such as 5 x 8 = went from 480 ms to 140 ms (median), because one run now
presses all four buttons. Every timed result in this run was correct.

| Step | Old median ms | Old p95 ms | New median ms | New p95 ms |
|---|---|---|---|---|
| One sum, four presses, four runs | 479.8 | 503.7 | 422.2 | 457.7 |
| One sum, four presses, one run | not possible | | 139.8 | 148.2 |
| One press, whole run | 118.2 | 140.4 | 103.8 | 123.1 |
| One press, in process | 14.1 | 28.6 | 12.0 | 26.6 |
| List 38 controls, whole run | 117.6 | 275.9 | 103.7 | 132.6 |
| List 38 controls, in process | 16.7 | 27.2 | 14.5 | 17.2 |
| First search for the window, in process | 20.2 | 50.6 | 19.8 | 22.8 |
| Launch and exit through run.sh | 106.0 | 115.9 | 70.2 | 76.9 |
| Program start and exit, without `open` | 4.6 | 5.3 | 4.7 | 6.0 |

There are 30 samples for each step and build, and 120 for one press. The window search row
is from the list runs.

## Where the time goes

Most of a single run is macOS starting the app through `open`. The program itself starts in
about 5 ms. The first call to another app takes about 20 ms, once for each run.

## What changed

1. One run can press several buttons, so the launch and the first call happen once.
2. `run.sh` no longer uses `open -W`. A run that also reads or presses controls gains less
   than the launch-only row, because `open -W` did part of its waiting while the app worked.
3. One call reads all attributes of a control, instead of up to six calls.

## Method

- Mac17,14 with Apple M5 Max, macOS 27.2 (26B123), on AC power, with other apps open.
- Blood 0.0.26, `blood build` with its default flags, signed with Apple Development.
- The old version was built from eed975c in `build/bench-old`. Then
  `python3 bench.py build/bench-old 30`. Both builds had the same `SIGN_IDENTITY`.
- Old and new runs alternate. Calculator is the other app, and nobody else uses it.
- Whole-run times come from the caller's clock. In-process times come from the app itself
  when `BLOOD_DRIVE_TIMING` is set. Timing mode adds one extra window search to each run.
  Since then, that search comes after the action, so it no longer has the cost of the first connection.
- p95 is the nearest-rank value. Raw numbers are in [bench.json](bench.json).
- Each listing must have the usual number of controls and an Equals button. Each sum uses
  new numbers, and the display must show the right product.

## Limits

- This is one Mac and one app. An app with more controls will take longer.
- Speed changes with the load on the Mac, so compare only numbers from the same run.
- The first listing after a pause sometimes lacks one unnamed group in Calculator's title
  bar. It happened with both builds. The cause is not confirmed.
