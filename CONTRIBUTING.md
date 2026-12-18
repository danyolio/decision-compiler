# Contributing to Decision Compiler

Thanks for contributing! Decision Compiler is a lightweight native macOS (Swift 6 + SwiftUI/AppKit) utility that turns short voice prompts into sharp decisions before pasting into your target app.

## Local Setup

- **Requirements:** macOS 14.0+, Swift 6.0+ / Xcode 16+
- **Bootstrap:**

```bash
git clone https://github.com/danyolio/decision-compiler.git
cd decision-compiler
cp Sources/DecisionCompiler/Config.swift.example Sources/DecisionCompiler/Config.swift
```

`Sources/DecisionCompiler/Config.swift` is gitignored so API keys are never committed. Without an API key configured, the app automatically runs in offline **Mock** mode.

## Common Commands

```bash
swift test                                        # Run the full unit test suite
swift run                                         # Launch from SwiftPM
./scripts/bundle-app.sh && open build/DecisionCompiler.app
bash -n scripts/bundle-app.sh scripts/release-shareable.sh
```

## Guidelines

- **Swift 6 Concurrency:** Keep shared models and services cleanly `Sendable` and main-actor isolated where appropriate.
- **No Secrets or Personal Paths:** Never commit `Config.swift`, API keys, `.dmg`/`.zip` artifacts, or hardcoded home-directory paths. Use synthetic keys/paths in unit tests only.
- **Privacy & Security:** Keep `SensitiveTextFilter` and `ContextSecretRedactor` intact when modifying clipboard capture or context indexing.
- **Tests:** Add or update `XCTest` cases in `Tests/DecisionCompilerTests/DecisionCompilerTests.swift` for new providers, watchers, parsers, or state transitions.

## Pull Request Checklist

1. `swift test` passes with 0 failures.
2. `bash -n scripts/bundle-app.sh scripts/release-shareable.sh` passes.
3. No API keys, local config files (`Config.swift`), or build outputs (`build/`, `dist/`) are staged.
4. Keep changes focused and update `README.md` only when user-facing behavior or shortcuts change.
