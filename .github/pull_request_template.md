## What doesn't work in the app without this

One or two sentences, with the task from TelegramMessenger/Loom#3576 or TelegramMessenger/telegram-macos#1244.

## Change

## Architecture

New code works on the Mac, Linux and Windows from its first request. A few lines are enough:

- **Shared part:** which file or type holds the logic, and which existing one does it extend or replace?
- **Platform step:** what is left for each system, and why can't it be shared?
- **Other systems:** how does it work on each of them? If it is for one system only, say what exists only there.
- **Run on:** which systems you ran it on. If you have no machine for one of them, write the code for it anyway and say that it wasn't run; we test it.

## Tests

What you ran, on which system, and what you couldn't check.
