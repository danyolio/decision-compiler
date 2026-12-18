# Decision Compiler

A macOS app that catches vague voice prompts, asks the 3–4 questions you missed, and pastes the finished prompt back into your app.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![MIT License](https://img.shields.io/badge/License-MIT-green)

> **Download:** [**DecisionCompiler.dmg**](https://github.com/danyolio/decision-compiler/releases/latest) *(Apple Silicon & Intel, notarized)*. Works with Claude, ChatGPT, and Gemini (API keys or CLI subscriptions), plus local models via Ollama and LM Studio.

---

## How It Works

1. **Speak or paste a prompt** using any dictation tool (OpenWhispr, Hex, Superwhisper, Wispr Flow, Apple Dictation, MacWhisper).
2. **Pick 3–4 quick answers.** Click an option, type your own (**`✎ Other`**), or press **`⌘D`** to go deeper.
3. **Press `Return`.** Your enriched prompt pastes straight into the app you were using.

For example, say **`"create an image"`** — it sees you left out a subject, asks what to draw, and gives quick picks for style, framing, and mood:

![Decision Compiler — Create an Image](docs/screenshots/hero-create-image.png)

Need more detail? Press **`⌘D`** to go deeper:

![Go Deeper — Depth 2 Pointed Decisions](docs/screenshots/deeper-client-email.png)

---

## Install

1. Download [**`DecisionCompiler.dmg`**](https://github.com/danyolio/decision-compiler/releases/latest) and drag **DecisionCompiler** to **Applications**.
2. Open it. *(Developer ID signed and notarized, so macOS opens it directly.)*
3. Open **`•••` → API Keys…** to paste a Gemini, OpenAI, or Claude key — or pick a signed-in `claude`, `codex`, or `gemini` CLI subscription, or select a local Ollama / LM Studio model.
4. Click **Auto-Paste** in the footer to grant Accessibility access. Press **`⌥Space`** anywhere to start.

---

## Modes & Dictation

Switch modes anytime from the floating cube, top bar, or **`✦`** menu bar icon.

| Mode | What it does |
|---|---|
| **Manual** *(default)* | Compiles only when you press `Return` or click **Compile**. |
| **Auto** | Opens and compiles automatically when a watched dictation finishes. |

- **Native watchers:** Built-in support for **OpenWhispr**, **Hex**, **Superwhisper**, and **Wispr Flow**.
- **Any other tool:** Highlight text and press `⌥Space`, or enable clipboard capture in **`•••` → Dictation Capture**.
- **Privacy:** Auto-mode ignores API keys, tokens, `.env` snippets, and file paths.

---

## Context & History

- **Attach context (`⌘K` or drag & drop):** Attach Markdown files, local folders, or GitHub repos (public or private via `gh auth`). It automatically skips `node_modules`, `.git`, and `.env`, redacts inline secrets, refreshes local edits, and steps up to a stronger model (e.g., `Haiku` → `Sonnet`, `Flash-Lite` → `Flash`) unless you override it.
- **Prompt history (`⌘Y`):** Search, copy, or re-open past prompts with all your choices intact.

---

## Shortcuts

| Shortcut | Action |
|---|---|
| `⌥Space` | Open or close *(captures highlighted text)* |
| `⌘K` | Attach file, folder, or GitHub repo |
| `⌘Y` | Search past prompts |
| `↑` / `↓` / `Tab` | Move between questions |
| `←` / `→` or `1`–`5` | Pick an option |
| `⌘D` / `⌘[` | Go deeper / step back |
| `⌘R` / `⌘E` / `⌘C` | Redo / edit prompt / copy |
| `Return` / `⌘↵` | Copy and paste into previous app |
| `Esc` | Stop or close |

---

## Models & Cost

| Provider | Model | In / Out (1M) | Cost / Prompt | First Card → Full | Notes |
|---|---|---|---|---|---|
| **Gemini** | `gemini-3.5-flash-lite` ★ *(default)* | `$0.30 / $2.50` | `~$0.0013` | **`1.21s → 1.88s`** *(measured)* | Fastest default |
| **Gemini** | `gemini-3.8-flash` (`LOW`) | `$0.75 / $3.75` *(intro)* | `~$0.0021` | **`3.31s → 4.81s`** *(measured)* | Balanced reasoning |
| **Gemini** | `gemini-4-neon` (`LOW`) | `$3.00 / $15.00` | `~$0.019` | **`7.98s → 9.32s`** *(measured)* | Deepest Gemini reasoning |
| **Claude** | `claude-haiku-5-5` ★ *(recommended)* | `$0.10 / $0.50` | `~$0.0003` | `~1.0s → 2.0s` *(est.)* | Cheapest and fastest |
| **Claude** | `claude-sonnet-5-5` | `$2.00 / $10.00` | `~$0.0055` | `~2.0s → 4.5s` *(est.)* | Deeper nuance |
| **OpenAI** | `gpt-5.4-mini` ★ *(recommended)* | `$0.75 / $4.50` | `~$0.0024–$0.0035` | `~1.4s → 3.0s` *(est.)* | Balanced speed and quality |
| **OpenAI** | `gpt-5.4-nano` | `$0.20 / $1.25` | `~$0.0007` | `~0.9s → 1.8s` *(est.)* | Lowest-cost OpenAI tier |
| **OpenAI** | `gpt-5.3-codex` (`low`) | `$1.75 / $14.00` | `~$0.007–$0.012` | `~3.0s → 7.0s` *(est.)* | Code and architecture |
| **CLI Subs** | `claude` / `codex` / `gemini` | Included | `$0 marginal` | `~3–6s` *(est.)* | Uses signed-in CLI |
| **Local** | **Ollama / LM Studio** *(Gemma, Qwen, Llama)* | Local | `$0` | `~2–7s` *(Apple Silicon)* | Auto-detected, 100% offline |
| **Offline** | `Mock` | Local | `$0` | `<0.2s` | Zero-key testing |

*Costs are estimated per prompt (~350 input / ~480 output tokens, Dec 2026 pricing); Gemini timings are measured and OpenAI/Claude timings are estimates.*

---

## Build from Source

Requires macOS 14+, Swift 6+, and Xcode 16+.

```bash
git clone https://github.com/danyolio/decision-compiler.git
cd decision-compiler
cp Sources/DecisionCompiler/Config.swift.example Sources/DecisionCompiler/Config.swift
swift test                    # 46 passing unit tests
swift run                     # Runs in offline Mock mode without a key
./scripts/bundle-app.sh       # Build and sign build/DecisionCompiler.app
```

To package a notarized `.dmg`:

```bash
xcrun notarytool store-credentials decision-compiler-notary \
  --apple-id "YOUR_APPLE_ID" --team-id "YOUR_TEAM_ID" --password "APP_SPECIFIC_PASSWORD"

NOTARY_PROFILE=decision-compiler-notary ./scripts/release-shareable.sh
```

If Accessibility permissions stop sticking after rebuilding, run:

```bash
tccutil reset Accessibility com.decisioncompiler.app
```

---

## License & Contributing

MIT License — see [LICENSE](LICENSE). Contributions welcome — see [CONTRIBUTING.md](CONTRIBUTING.md).
