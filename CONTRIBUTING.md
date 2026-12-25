# Contributing to Loom

> **From 25 December 2026, 14:00 UTC, until the full Telegram app runs on Linux and Windows, we take only work that brings that closer, refactoring that gives all platforms one implementation, and the removal of code we no longer need. Everything else becomes a draft until after the launch**: https://github.com/TelegramMessenger/Loom/issues/3576
>
> **From 25 December 2026, 15:00 UTC, new code is written for the Mac, Linux and Windows at once.** One implementation holds the logic, and each system adds only the smallest step it needs. A request that adds something new for one system and leaves the others for later isn't taken, unless the thing exists only on that system, such as the Windows registry or a Linux desktop portal. Describe the architecture in the request: the shared part, the step for each system, and the existing code it extends or replaces.

Open pull requests against `main`. Only finished work, no drafts. The [house rules](README.md#contributing) apply to every change:

- **No unsafe code**, not for speed and not in tests or benches. `scripts/unsafe-diff.sh` checks the lines you add.
- No comments in code; clear names instead.
- No product views in the engine: new element kinds are generic primitives only, and product visuals go in a host prelude. `Tests/Fixtures/element-kinds.json` only shrinks.
- One implementation for every platform: the rules, state and timing of a control are in LoomCore, and LoomUI and LoomDesktop only show them ([where code goes](docs/architecture.md#one-implementation-thin-shells)).
- A performance change states its measured before and after numbers, in Release.
- Loom examples in the documentation compile (`DocsExampleTests`). Write `<!-- fragment -->` above a `loom` block that uses names it doesn't declare. A block with `…` isn't checked.

Run the tests with `swift test`.

**One open pull request per person in this repository**, also while it waits for our review (since 24 December 2026). Open the next one when it is merged or closed. Requests that were already open that day stay. Put small fixes that belong together into one request.

## What is needed now

The goal is the full Telegram app on Linux and Windows. The tasks are in [telegram-macos#1244](https://github.com/TelegramMessenger/telegram-macos/issues/1244). In Loom, work that this app needs in order to open its screens comes first.

The perf arena below stays open too.

## Perf arena

Speed work is a game with rounds. Every bench in [`Benchmarks/LoomLayoutBench`](Benchmarks/LoomLayoutBench/README.md) has a record per platform for time, energy, instructions, memory, GPU time and commits per frame.

- **Win a round:** beat a record by at least 3%, beyond noise, with a p95 that is not worse, and get merged.
- **Break nothing:** no other track, bench or platform gets worse, all tests pass, and day and night pictures stay identical.
- **Pay:** round *n* pays 50 × 1.25^(n−1) points, up to 300. A gain of 15% or more pays ×1.5. Points go to the [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md).
- **A regression** traced to a winning change takes the round back and opens it again.
- **Only the reference machine counts.** A maintainer starts it with `/arena` on your pull request.

```sh
tools/arena/arena table chat-fling-live
tools/arena/arena run chat-fling-live
git worktree add ../loom-base origin/main && tools/arena/arena duel --base ../loom-base chat-fling-live
```

Pick a bench from the issues labelled [`arena`](https://github.com/TelegramMessenger/Loom/labels/arena). The full rules are in [`tools/arena/README.md`](tools/arena/README.md).
