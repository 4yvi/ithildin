# Contributing

Thanks for helping! Bug reports, ideas and pull requests are welcome.

## Setup

Requires macOS 26 or later on Apple silicon, Xcode 26 or later and CMake (`brew install cmake`).

```sh
scripts/build-native.sh # whisper.cpp, llama.cpp and ONNX Runtime into Vendor/, once
swift build
swift test
scripts/package.sh      # dist/Ithildin.app
```

Try things on invented data, so that your own calendars, recordings and Claude Code settings stay untouched:

```sh
swift run Ithildin --demo --state work
```

`ITHILDIN_HOME=<empty folder>` does the same for the settings and files of a normal run.

How it is put together: [docs/architecture.md](docs/architecture.md).

## Guidelines

- Logic lives in the `*Core` modules, without UI code, and is covered by tests.
- Light effects are checked against golden files, see [Tools/golden](Tools/golden). Run `--bench` from a release build after changing how something is drawn.
- `scripts/snapshots.sh` paints every state, calendar and page of the settings into `dist/snapshots`. Look through them after changing a view, and run it with `--readme` if the pictures of the README have changed.
- Nothing may run while the notch is idle: no timers that only wait, no display link.
- `~/.claude/settings.json` is changed only by the Connect and Disconnect buttons, with a copy first.
- Use only invented events, names and addresses in tests and screenshots.
- Follow [Conventional Commits](https://www.conventionalcommits.org/) and update `CHANGELOG.md` under *Unreleased*.

By contributing you agree that your contributions are licensed under the MIT License.
