# Coach replay

Scores the workout planner against what you really lifted, so a new planner can be compared with today's.

## What it measures

For every workout that had a plan and logged sets, two plans are scored the same way: **shown** (the plan the app stored) and **engine** (rebuilt today from only the earlier workouts).

| | Metric | Meaning | Better |
|---|---|---|---|
| 1 | unseenWeight | planned weights you have never used on that lift | lower |
| 2 | belowLowest | planned weights lighter than your lightest ever on that lift | lower |
| 3 | usableSets | planned working sets you did (same weight, reps within 1) | higher |
| 4 | topWeightError | how far the planned top weight was from yours (median) | lower |
| 5, 6 | set and warm-up count match | lifts with the same number of sets | higher |
| 7, 8 | copied, identicalPlans | how much the plan repeats your last session of that type | information |
| 9, 10 | followed, covered | planned lifts you did; done lifts that were planned | information |

## How to run

1. Put your history in `~/Library/Application Support/LightStackCoachTest/history.json`.
2. Run `scripts/coach_replay.sh`. Reports (`.md` and `.json`) land in `reports/` next to it.
3. After changing the planner, run `scripts/coach_replay.sh --baseline <earlier report.json>`. It fails if one of metrics 1-6 for the engine got more than 2 points worse.

## Privacy

This repository is public. Your history and reports stay outside it; the script refuses paths inside it. Never paste them into code, docs, issues or pull requests. Test data in the repo is invented.

## Limits

- Engine only: no AI call, and none of the checks the app runs on the plan afterwards.
- Goals, nutrition, notes and "too easy / too hard" answers are not in the file, so the engine runs without them. Focus is muscle growth, rest 90 s, 45 minutes when a workout has none.
- It compares with what you did, which is not always what was best.
- `LightstackTests/CoachReplayRunTests` skips itself without a history file, so CI never runs it.
