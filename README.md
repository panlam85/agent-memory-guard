# Agent Memory Guard

Agent Memory Guard is a native macOS menu-bar app that watches system memory, groups the large app families you care about, and temporarily pauses runaway AI-agent work before the Mac runs out of headroom.

It is a separate companion to Approval Assistant. It does not modify or replace Approval Assistant.

## What it watches

- macOS memory pressure, physical memory used, compressed memory, and remaining headroom;
- Terminal plus all of its shell, Codex, Claude, build, and compiler descendants;
- ChatGPT and its helper processes;
- Claude and its helper processes;
- Google Chrome and its renderer/helper processes; and
- identifiable Codex CLI, Claude CLI, and TypeScript compiler workloads.

The dashboard samples every five seconds and keeps 15 minutes in memory. A macOS warning or critical-pressure event requests an immediate extra scan while automatic guarding is on. The app stores action summaries locally, but never stores Terminal contents, command lines, repository paths, or source code.

The dashboard opens on first launch. After that, use the memory-chip menu-bar icon and choose **Open Memory Dashboard…**. Developers can force it open with `open "build/Agent Memory Guard.app" --args --dashboard`.

## Automatic guard policy

Automatic guarding is **off on first launch** so you can inspect the live grouping before allowing signals.

When enabled, the default policy acts when either:

- macOS reports critical memory pressure;
- memory headroom falls to 2 GB; or
- managed agent/compiler memory reaches 20 GB and grew by at least 0.5 GB over roughly 30 seconds.

The app pauses the largest active TypeScript compiler tree first. If there is no compiler, the optional fallback pauses the largest Codex or Claude CLI agent hosted by Terminal. It never automatically pauses Chrome, ChatGPT, Claude's desktop UI, Terminal itself, or an unrelated process that merely mentions `tsc`.

Pausing uses `SIGSTOP`; it does not kill the process or discard its state. Resuming uses `SIGCONT`. Automatic workloads resume only after pressure is normal, headroom is at least 6 GB, active managed work is below 80% of the limit, and those conditions remain healthy for 30 seconds.

The app records PID plus process start time before signaling. That prevents a recycled PID from being resumed later by mistake. Normal quit resumes every process the app paused. If the app or Mac exits unexpectedly, the next launch reads the recovery file and resumes only still-matching processes.

## Build and run

Requirements: macOS 14 or later and Xcode Command Line Tools.

```sh
./scripts/build-app.sh
open "build/Agent Memory Guard.app"
```

Install it for the current user:

```sh
mkdir -p "$HOME/Applications"
ditto --rsrc "build/Agent Memory Guard.app" "$HOME/Applications/Agent Memory Guard.app"
open "$HOME/Applications/Agent Memory Guard.app"
```

The build is ad-hoc signed for local use. The app is not sandboxed because macOS process inspection and same-user `SIGSTOP`/`SIGCONT` are its core functions. It makes no network requests and does not need Accessibility or Automation permission.

## Tests

```sh
swift test --disable-index-store --enable-xctest --disable-swift-testing
```

The suite covers pressure policy and recovery hysteresis, process-family classification, false-positive TypeScript protection, local recovery-file permissions, live read-only scanning, and a controlled child-process `SIGSTOP`/`SIGCONT` round trip.
