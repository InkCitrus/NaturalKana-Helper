# Contributing to NaturalKana Helper

Thank you for your interest in contributing! NaturalKana Helper is a standalone macOS menu-bar AI writing and phrasing helper built with Swift, SwiftUI, and AppKit (plus the stdlib-only `tools/nk_history.py` CLI).

## Scope

- Active maintenance focuses on the standalone macOS menu-bar app under `NaturalSuggestCore/` and tooling under `tools/`.
- Upstream multi-platform input-method history remains in Git history (see [docs/UPSTREAM.md](docs/UPSTREAM.md)), but PRs should target the standalone helper only.
- Keep zero external runtime dependencies: Swift targets use Apple system frameworks only, and `tools/nk_history.py` uses Python 3 standard library modules only.

## Local Development Setup

Prerequisites:
- macOS 13+ (Apple Silicon verified)
- Xcode Command Line Tools with Swift 6+ (`xcode-select --install`)
- Python 3 (for tooling, tests, and privacy checks)

### Build the App

For disposable local builds (ad-hoc signed):

```sh
NATURALKANA_SIGN_IDENTITY=- bash tools/build_standalone_helper.sh
```

To keep macOS Accessibility / Device Control permissions across rebuilds, configure a fixed local signing certificate once as described in [docs/STANDALONE_HELPER.md#fixed-local-signing](docs/STANDALONE_HELPER.md#fixed-local-signing), then run:

```sh
bash tools/build_standalone_helper.sh
```

The built app is placed at `.build-local/standalone/NaturalKana Helper.app`.

## Verification Checklist

Run these checks before opening a pull request:

1. **Swift tests** (CI runs the layout suite separately so AppKit main-actor layout does not collide with timing tests):

   ```sh
   swift test --package-path NaturalSuggestCore --skip SuggestionCardLayoutTests
   swift test --package-path NaturalSuggestCore --filter SuggestionCardLayoutTests
   ```

   > On Command Line Tools setups where the default SDK lacks `SwiftUIMacros`, pass `--build-system swiftbuild --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk` (see [docs/STANDALONE_HELPER.md#tests](docs/STANDALONE_HELPER.md#tests)).

2. **Python tool tests**:

   ```sh
   python3 -m unittest discover -s tools/tests
   ```

3. **Shell script syntax & UTF-8 check**:

   ```sh
   perl -ne 'if (/\$[A-Za-z_][A-Za-z0-9_]*[\x80-\xff]/) { print "$ARGV:$.: $_"; $bad = 1 } close ARGV if eof; END { exit $bad }' tools/*.sh
   for f in tools/*.sh; do LC_ALL=en_US.UTF-8 bash -n "$f"; done
   LC_ALL=en_US.UTF-8 /bin/zsh -n tools/open_standalone_permissions.command
   ```

4. **Public-source & privacy check (required)**:

   ```sh
   python3 tools/check_public_source.py
   ```

   Never commit API keys, `Config/Local*.json`, signing certificates, `.build-local/`, personal history files, or `/Users/<username>/` paths.

## Localization Rules (`ui_strings.json`)

All user-facing UI strings use `UIText.t(...)` backed by `NaturalSuggestCore/Sources/NaturalSuggestCore/Resources/ui_strings.json`:

- Every key must provide `"en"` and `"ja"` translations.
- Keep exact `%@` placeholder counts identical across source, `"en"`, and `"ja"`.
- Do not include literal newline characters (`\n`) or duplicate JSON keys.

## Pull Request Workflow

1. Branch from `main`.
2. Keep changes focused and include regression tests for bug fixes or new behavior.
3. Verify prompts remain general and cross-model (do not hardcode single-domain examples).
4. Ensure all CI checks (`Standalone helper core` and `Build Standalone Helper`) pass before merging.
