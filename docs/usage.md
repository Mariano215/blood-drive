# Usage and cost

Blood Drive counts what model calls use and estimates the cost. All of it stays on this Mac, in
`~/Library/Application Support/Blood Drive/`. Nothing is sent anywhere.

## The command

| Command | What it does |
|---|---|
| `build/blood-drive usage` | Prints today and this month, by model and purpose. |
| `build/blood-drive usage --json` | The same as JSON. |
| `build/blood-drive usage limit day 5` | Sets a limit in dollars for a `task`, `day` or `month`. `off` removes it. |
| `build/blood-drive usage delete` | Deletes the records of model calls. Limits, prices and the action log stay. |
| `build/blood-drive report actions 20` | Prints the last 20 actions. |
| `build/blood-drive report session ID` | Prints the minutes, actions and estimated cost of a session. |
| `build/blood-drive report sent` | Prints what was reported as sent to cloud services, by day. |

Each `report` also takes `--json`.

Every cost is an estimate. The provider's bill decides. Blood Drive can't see a free tier or a discount.
A model on this Mac shows "no usage fee". A cloud model that is not in the price list shows
"price unknown", never $0.

## Limits

- The default is $2 a day for cloud models, with no limit for a task or a month.
- From 80% there is a warning. At 100%, `allow` refuses the next cloud call. A call that already
  runs can go over.
- An unknown price can't be limited. The reply says so, and `ask` then makes no call.
- Days and months follow the Mac's local time.
- Limits only work for clients that ask with `allow` and report with `record`. After `delete`, the
  count starts again from zero.

## How long records are kept

`keep_records` in `settings.json` is for the model calls and the action log:

| Value | Meaning |
|---|---|
| `30_days` | The default. Older details are deleted when the app starts, once an hour, and on a new day. |
| `off` | No details are written. The ones that exist are deleted with the next action or model call, or within an hour. |
| `forever` | Nothing is deleted. |

If the value is wrong, nothing new is written and nothing is deleted, and the reports say so. The
limits work with every value: `spending.json` has only sums, for each day and task. If the app ends in the
middle of a cleanup, the old file stays whole.

The voice app has its own file, `usage.jsonl`, in the same folder. It follows `keep_records` too. Its old lines are removed only while
the voice app or its window runs. The background app does not clean that file, so old lines can stay longer than 30 days.

## The action log

`actions.jsonl` has one line for each request in an app: time, session, app, kind of action, how many were
done, how long it took with your answers (`ms`), your answers and the result. `names` has the buttons and menu items that were in the app, at most
80 characters each. It never has typed text, or the name or content of a field, or a name that was not found.
A button's name can still hold private words, for example the name of a person or a file.

## What left this Mac

`report sent` has one state for each day:

- `sent`: a program reported a cloud service. For voice, it has the connected time with Google. That
  is the time the connection was open, also in silence, because Google counts it too.
- `none_reported`: records were on, and no program reported one.
- `not_recorded`: records were off for some time that day, or the file is damaged. Nobody knows.

Only what programs report with `record` is here. It is no proof that nothing else was sent.
The time of a session goes from its first to its last sign, or it is the connected time if that is longer.

## Files

| File | Content |
|---|---|
| `model-usage.jsonl` | One line for each report, with mode 0600. |
| `actions.jsonl` | The action log, with mode 0600. |
| `spending.json` | The cost of each day and task, for the limits. If it is damaged and a limit is set, cloud calls are refused until `usage delete`. |
| `record-days.json` | On which days records were on or off. |
| `limits.json` | Such as `{"day":"5","month":"40"}`. A limit that is absent is off. If the file is damaged, the default applies. |
| `prices.json` | Your own prices, in the format of `usage/price_list.blood`. For a model in it, only your prices count. |

A line has the time, task, session, provider, model, purpose, units, cost, price list version,
response time and result. It never has what was said, typed or shown, or a button or window name.
Texts with spaces are refused. Damaged lines are skipped, and the summary counts them.

Costs are whole nano-dollars: 1,000,000,000 is one dollar.

## Requests

```json
{"id":6,"op":"record","call":{"provider":"google","model":"gemini-live-duplex-1","purpose":"voice",
 "task":"t1","session":"abc","counting":"total","units":[{"kind":"audio_seconds","count":42}],
 "response_ms":420,"result":"ok"}}
{"id":7,"op":"allow","call":{"provider":"google","model":"gemini-live-1","task":"t1"}}
```

(Send each on one line.) Only `provider` and `model` are required.

- `provider`: `local` for a model on this Mac. An Ollama model whose name ends in `cloud` is not local.
- `counting`: `change` (the default) if the units come on top of earlier reports. `total` if they are
  the session so far. Then a later report replaces the earlier one, and only the difference is added.
  gemini-live-duplex-1 reports totals. gemini-live-1 reports changes.
- `result`: `ok` (the default), `failed` or `stopped`.
- `estimated`: `true` if the provider gave no counts, so the units are the most that the call can have used.
- `units`: `input_text`, `input_audio`, `input_image`, `cached_text`, `cached_audio`, `cached_image`,
  `output_text`, `output_audio`, `audio_seconds`, `audio_video_seconds`, `standby_seconds`,
  `searches` and `other`. All but the seconds and searches are tokens. No unit is part of another: take cached tokens
  out of the input, and add thinking tokens to `output_text`. If a unit has no price, the cost is unknown.

Both replies have a `meter`:

```json
{"id":6,"ok":true,"meter":{"limit":"ok","price_known":true,"session_nanodollars":63000000,
 "task_nanodollars":63000000,"day_nanodollars":63000000,"month_nanodollars":63000000}}
```

`limit` is `ok`, `near` or `reached`, and `warning` has a text for the user if there is one. A long
session should end itself when `record` says `reached`.

## Prices

`usage/price_list.blood` has each price with its source, the day it was checked and the day it
starts. The Google prices are for the paid standard tier, and the Claude prices for Anthropic's own API. Google does not say in which time zone a price
starts, so the list uses UTC. Searches and Gemini 4 models have no price in it.
