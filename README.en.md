# NaturalKana Helper

[中文](README.md) · [Detailed Guide](docs/STANDALONE_HELPER.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Maintenance](docs/MAINTENANCE.md)

A lightweight macOS menu-bar AI phrasing helper that works alongside whatever input method you already use. Finish a sentence, press a shortcut to see how a native speaker would read it and how to phrase it more naturally, then apply it in place with a click or number key.

Current version: **2.0.1** (Apple Silicon Mac, zero bundled third-party dependencies). Independently maintained from the menu-bar helper in [NaturalKana](https://github.com/cyber917/NaturalKana).

<p align="center">
  <img src="docs/images/suggestion-intent-card.png" alt="NaturalKana Helper reader gloss and intent rewrite card" width="560">
</p>

<p align="center">
  <img src="docs/images/history-browser-sync.png" alt="Desktop History window and live-synced Browser view" width="820">
</p>

## What It Does

- **Sentence-level check & safe replacement**: Checks your selection, or the sentence at the cursor when nothing is selected (including the last sentence at the end of a field). Verifies the original text before replacing, with native selection support for Typora and standard editors.
- **See how it actually reads**: Every check includes a short one-sentence gloss of how a typical reader would understand your original sentence—even when the grammar is already natural and no rewrite is offered—so a grammatically fine sentence won't hide an unintended meaning.
- **"What I meant…" intent check**: When the reading doesn't match what you wanted to say, open **What I meant…** on the card and describe your intent in Chinese, English, or any language you're comfortable with. The helper points out the exact gap and offers rewrites in the original sentence's language, using the same verified replacement flow.
- **Alternative tones for correct sentences**: When your sentence is already grammatically natural, the card marks it as such and offers more polite or formal alternatives (such as Japanese 丁寧語 or written-style English). Casual variants for polite drafts can be turned on in Settings.
- **On-demand explanations**: Click `?` or press `Option + number` to see a concise reason behind a rewrite. Nothing is sent unless you ask, and the AI explanation language can be chosen independently of the app interface language.
- **Six languages & whole-word highlights**: Supports Japanese, English, Chinese, Korean, French, and Russian with auto-detection and per-language toggles. Highlights whole changed expressions and leaves punctuation alone.
- **Standalone settings**: Works with OpenAI, DeepSeek, Qwen, Gemini, Claude, Kimi, or local/LAN servers. API keys default to a device-bound AES-256-GCM encrypted local file (`0600` permissions, excluded from backups) so updates don't keep prompting for your system password, with a one-click switch to macOS Keychain in Settings.
- **Accepted-rewrite history & flexible Anki card creation**: Records entries strictly when you accept/replace a suggestion into local `history.json`. Open **History…** (`⌘Y`) to pick sentences in **Inbox**, copy the Agent prompt to inspect your installed Anki note types (`anki-info`) and pick the best matching template for any language via `add-note` or custom-column TSV export, or click **Open in Browser** for a loopback web view synced two-way in real time with `history.json` (keeping isolated `<p class="sentence">` nodes for optional Yomitan hover). For Japanese vocabulary when `Lapis` is installed, `add-lapis` is available as an optional helper, and **Yomitan / Yomitan API** (`127.0.0.1:19633`) is completely optional and skipped automatically when unconfigured (see [ANKI_LAPIS_AGENT.md](docs/ANKI_LAPIS_AGENT.md)).

## Shortcuts

| Action | Default shortcut |
| --- | --- |
| Check selection or sentence at cursor | `Control + Option + J` |
| Select all and check | `Control + Option + Shift + J` |
| Apply a suggestion | Click it or press `1–9` |
| Explain a suggestion | Click `?` or press `Option + number` |
| Open rewrite history | `Command + Y` |
| Close card | `Esc` |

## Download & Build

### Option 1: Download from GitHub Actions / Releases

Every push to `main` and every `v*` tag automatically builds `NaturalKana Helper.app`:

- Grab the latest zip from **Actions → Build Standalone Helper**, or download a tagged version from **Releases**.
- Unzip and move `NaturalKana Helper.app` into `~/Applications` or `/Applications`.

> CI builds use ad-hoc signing, so macOS may ask you to re-enable Accessibility / Device Control permission after updating. If you update frequently and want permissions to stick across builds, build locally with your own signing certificate below.

### Option 2: Build locally

Pin a local code-signing certificate once (see [fixed local signing](docs/STANDALONE_HELPER.md#fixed-local-signing)), then run:

```sh
bash tools/build_standalone_helper.sh
```

The built app lands at `.build-local/standalone/NaturalKana Helper.app`; move it to `~/Applications` to install.

## First Run

1. The helper lives in the menu bar (no Dock icon). Click the speech-bubble icon to open **Settings**, add your provider endpoint and API key, and turn on suggestions. **Open at Login** and **Keyboard shortcuts** are under **Settings → General**, and **Check for Updates…** is under the **Help ▸** submenu.
2. Grant text-control access in **System Settings → Privacy & Security → Accessibility** (or **Device Control and Data Access** on newer macOS). If permissions ever need a refresh after an update, run `zsh tools/open_standalone_permissions.command` or see [permission notes](docs/STANDALONE_HELPER.md#permissions-after-updates).

## Privacy & Credits

- Checks send only the current sentence (up to 200 characters), your phrasing preferences, and any matching lexicon entries directly to the provider you configure. API keys stay locally in an AES-256-GCM encrypted `0600` file excluded from backups (or macOS Keychain via a one-click setting under **Settings → Provider**).
- Derived from [NaturalKana](https://github.com/cyber917/NaturalKana) (built on azooKey and azooKey-Desktop). Original git history and licenses are preserved in [LICENSE](LICENSE), [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), and [UPSTREAM.md](docs/UPSTREAM.md).
