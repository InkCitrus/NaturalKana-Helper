# NaturalKana Helper

[中文](README.md) · [Build and usage](docs/STANDALONE_HELPER.md) · [Maintenance](docs/MAINTENANCE.md) · [Changelog](CHANGELOG.md)

An independently maintained macOS AI polishing helper derived from [NaturalKana](https://github.com/cyber917/NaturalKana). Use your existing input method, write a sentence, and press a shortcut to view and apply suggestions.

Current version: **1.9 (build 20)**, verified on Apple Silicon. Independently maintained in the private [InkCitrus/NaturalKana-Helper](https://github.com/InkCitrus/NaturalKana-Helper) repository.

## Features

- Check the selection, or the sentence around the caret when nothing is selected. At the field's end, check its last sentence.
- Apply a suggestion only to its recorded range after checking that the original text still matches.
- Japanese, English, Chinese, Korean, French, and Russian, with separate online language switches.
- Reader interpretation & intent check: each check returns a concise one-sentence gloss of how a typical reader would understand the original draft (in the configured AI explanation language), even when no rewrites are offered. An optional **What I meant…** entry lets you describe your intended meaning in a familiar language, highlights the exact gap, and offers target-language rewrites using the same verified replacement flow.
- Correct sentences are marked as grammatically natural and still get more polite or formal versions, such as Japanese 丁寧語 or written-style English. Casual versions of polite sentences are off by default; turn on **Casual versions of correct sentences** in settings.
- On-demand explanations: click **?** next to a suggestion or press Option + its number to get a short reason, in the independently selected explanation language. Nothing is requested unless you ask, so ordinary checks use no extra tokens.
- Punctuation is not checked: suggestions never add a final period or question mark the draft lacks, and punctuation changes are not highlighted.
- AI-supplied change fragments arrive with each rewrite. Validated fragments highlight whole changed expressions; missing or malformed annotations use plain text without an extra request.
- A standalone settings window, configurable shortcuts, and macOS Keychain storage.

The six built-in sample sentences were checked with DeepSeek. Other provider integrations are inherited from upstream. This derivative maintains the standalone macOS helper; upstream keyboard, input-method, and Windows sources remain available as reference.

## Build and use

Verified environment: Command Line Tools **Swift 6.4**, **macOS 26.5 SDK**, **arm64**. Before the first build, create a Code Signing certificate as described in [fixed local signing](docs/STANDALONE_HELPER.md#fixed-local-signing), then pin its SHA-1 fingerprint:

```sh
python3 tools/standalone_signing.py --configure <40-character-SHA1-fingerprint>
```

For subsequent builds, run from the repository root:

```sh
bash tools/build_standalone_helper.sh
```

Output: `.build-local/standalone/NaturalKana Helper.app`. Install it at a fixed Applications location, then remove the staging copy. See [standalone documentation](docs/STANDALONE_HELPER.md) for build parameters, system permissions, and test commands.

The Git-ignored `Config/LocalSigning.json` stores only the certificate fingerprint; the private key stays in Keychain. Builds reuse that exact identity and stop if it is unavailable, with no automatic ad hoc fallback. On first use, verify that `codesign` is requesting your signing key before choosing **Always Allow** to avoid repeated approval for that key.

After changing signers, reading the saved provider API key may require a separate Keychain password confirmation. If the requester is **NaturalKana Helper** and the item is **NaturalKana.provider**, it is this app's saved provider credential. Enter the Keychain password on your Mac and choose **Always Allow**; **Allow** covers only that access. This permission is separate from the signing key and system text-control permission, and the password prompt may not offer Touch ID. See [Apple's Keychain permission guide](https://support.apple.com/guide/keychain-access/kyca1243/mac).

The app lives in the menu bar and does not normally appear in the Dock. Open its settings, configure your own provider and API key, and enable suggestions. On the verified macOS 27 English interface, permission is under **System Settings → Privacy & Security → Device Control and Data Access**.

## Permission denied after an update

An enabled switch can still refer to the previous build. Earlier builds used ad hoc signing, so an update changed the code identity. macOS also validates that identity, rather than relying only on the app name or path. Builds now default to a fixed local certificate to preserve identity across updates. The first transition from ad hoc signing still requires reauthorization; changing certificates, installation locations, or system policy may also require confirmation.

1. Quit the helper and open **Device Control and Data Access** above; older macOS versions may call it **Accessibility**.
2. Remove only the old **NaturalKana Helper.app** entry.
3. Click `+`, add the app from its actual installed location (usually `~/Applications/NaturalKana Helper.app`), and enable it. Complete any Touch ID/password prompt yourself.
4. Reopen the helper and test **Control + Option + J**.

Double-click the [permission repair guide](tools/open_standalone_permissions.command), or run:

```sh
zsh tools/open_standalone_permissions.command
```

It reveals the installed app in Finder and tries to open the corresponding privacy pane. You still confirm access in System Settings. It does not reset TCC, re-sign, or launch the app. See [permissions after updates](docs/STANDALONE_HELPER.md#permissions-after-updates) for details and path options.

| Action | Default shortcut |
| --- | --- |
| Check selection or caret sentence | Control + Option + J |
| Select all and check | Control + Option + Shift + J |
| Apply a suggestion | Click it or press its number |
| Explain a suggestion | Click its ? or press Option + its number |
| Dismiss suggestions | Esc |

Typora uses native selections and verifies the copied original before replacement. For ambiguous math/table content, select the prose explicitly. CotEditor uses the standard text-field path.

Each checked sentence or selection must be one line and at most 200 characters. Some apps require an explicit selection. Ambiguous Russian abbreviations such as `г.` can require manual selection, and conservative French language gates may reject some short phrases.

## Maintenance and verification

`main` is this derivative's only maintenance branch and holds its full history. `origin` points to the private derivative repository and `upstream` tracks NaturalKana. Generic fixes and standalone adaptation are kept in separate commits. See [maintenance notes](docs/MAINTENANCE.md).

Version 1.9 passed **273 tests in 56 suites**; version 1.4 also passed **29,216 cases** in independent local property harnesses. These checks do not guarantee correct rewriting of arbitrary input.

## Provenance, privacy, and licenses

The adaptation baseline is NaturalKana commit `9edd364d502d8344d581d7602efc8ec98a199491`; original Git history is retained. See [upstream provenance](docs/UPSTREAM.md) for source links and reference documentation.

Online checks send the current sentence, expression preferences, and matching vocabulary directly to the configured provider. User API keys stay in macOS Keychain and are not included in source or tests.

[LICENSE](LICENSE), [third-party notices](THIRD_PARTY_NOTICES.md), and [licenses/](licenses/) are retained. NaturalKana derives from azooKey and azooKey-Desktop; their code, dictionaries, models, and data retain their respective licenses.

Settings → General separates the interface language from the AI explanation language. Explanation language controls reader meanings, intent checks, and explanations; rewrites stay in the original language. The suggestion list scrolls within the available screen space to keep the original sentence visible.
