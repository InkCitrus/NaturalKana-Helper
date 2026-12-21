# Standalone macOS polishing helper

NaturalKana Helper is an independently maintained macOS polishing helper derived from NaturalKana. It retains upstream Git history, the original license, third-party notices, and bundled language resources. See [maintenance](MAINTENANCE.md), [changelog](../CHANGELOG.md), and [provenance](UPSTREAM.md).

Upstream: https://github.com/cyber917/NaturalKana

Adaptation baseline: `9edd364d502d8344d581d7602efc8ec98a199491`.

## Branch and remotes

- `main` is this derivative's only maintenance branch. The earlier `standalone-helper` branch was fully contained in `main` and was deleted on 2026-10-27.
- `origin` points to the public [InkCitrus/NaturalKana-Helper](https://github.com/InkCitrus/NaturalKana-Helper) repository; `upstream` points to NaturalKana.
- Keep generic provider, sentence-selection, and highlighting fixes separate from standalone packaging commits so they can be proposed upstream independently.

## Build

Configure [fixed local signing](#fixed-local-signing) once, then run `bash tools/build_standalone_helper.sh` from this repository. The verified environment is Command Line Tools Swift 6.4 with the macOS 26.5 SDK. This local build targets arm64; it does not require the full Xcode application or an Apple developer account.

Output defaults to `.build-local/standalone/NaturalKana Helper.app`. `NATURALKANA_HELPER_OUT` selects another staging directory. Keep one installed application and remove the staging application after installation.

The app uses bundle ID `com.inkorange.naturalkana.helper.standalone` and a standalone settings window that does not require the input method. It retains the existing `NaturalKana` defaults suite for preferences. For API keys, standalone builds default to a device-bound AES-256-GCM encrypted file under `~/Library/Application Support/NaturalKana Helper/credentials.enc` (`0700` directory, `0600` file, excluded from Time Machine / iCloud backups) so ad-hoc or self-signed updates do not repeatedly prompt for the login Keychain password; users can switch between local encrypted storage and macOS Keychain in one click under **Settings → Provider**. It runs in the menu bar and includes its icon and license resources.

## Fixed local signing

The build pins an existing Code Signing identity and reuses it across builds. Create it once in **Keychain Access → Certificate Assistant → Create a Certificate**:

1. Use a recognizable name such as **NaturalKana Helper Local Signing**, **Self Signed Root**, and **Code Signing**. Choose **Let me override defaults** if setting a longer validity, for example 3650 days.
2. Keep the code-signing defaults and store the certificate in the **login** keychain.
3. Open that certificate's **Trust** settings and set only **Code Signing** to **Always Trust**. Leave the overall trust selector and other uses at their defaults. Close the window and complete system authentication yourself.
4. List valid identities and pin the exact 40-character SHA-1 fingerprint shown for your certificate:

```sh
security find-identity -v -p codesigning
python3 tools/standalone_signing.py --configure <40-character-SHA1-fingerprint>
bash tools/build_standalone_helper.sh
```

`Config/LocalSigning.json` is ignored by Git and contains only `identity_sha1`. The certificate and private key remain in Keychain; the tool never exports them or stores a password. On the first signature, macOS may request key access: check that the requester is **codesign** and the key is your signing certificate before choosing **Always Allow**. This is specific key access, separate from the app's text-control permission.

The saved API key has its own storage choice under **Settings → Provider → Key storage**:

- **Local encrypted file (default for standalone)**: Encrypts keys with AES-256-GCM (`HKDF-SHA256` derived from this Mac's hardware UUID, UID, and a fresh per-write 32-byte salt) in `~/Library/Application Support/NaturalKana Helper/credentials.enc` (`0700` directory, `0600` file, `isExcludedFromBackup = true`, rejecting symlinks). Existing Keychain keys migrate automatically on first read (or immediately when switching modes in Settings), so future ad-hoc or self-signed updates never prompt for the login Keychain password again.
- **macOS Keychain (optional one-click switch)**: Moves saved keys back into the login Keychain and deletes `credentials.enc`. Note that because ad-hoc and self-signed certificates have no Apple `TeamIdentifier`, macOS binds login Keychain items to the current build's `cdhash` partition, so rebuilding without an Apple Development certificate will prompt for the Keychain password again in Keychain mode. If you prefer Keychain mode without password prompts across rebuilds, sign with a free **Apple Development** certificate (which includes your Apple `TeamIdentifier`) and re-pin its SHA-1 fingerprint with `python3 tools/standalone_signing.py --configure <SHA1> --replace`; the helper then uses `NaturalKana.provider.team` and migrates automatically from `NaturalKana.provider`. Do not broaden Keychain access to all applications.

Ordinary builds require the pinned identity to be valid and available. Missing configuration, malformed fingerprints, untrusted or missing identities stop the build before compilation. Other available certificates are never silently selected. Preserve this local configuration and the same key when updating the source. If the key is lost, restore the original identity or deliberately rotate with `--configure <new-fingerprint> --replace`; a new signer may require reauthorization.

`NATURALKANA_SIGN_IDENTITY=<40-character-SHA1-fingerprint>` explicitly overrides the pin for one build. Ad hoc signing is available only when explicitly requested with `NATURALKANA_SIGN_IDENTITY=- bash tools/build_standalone_helper.sh`, for disposable builds. Using that mode for the installed app can invalidate its existing permission record.

Local validation signed two different code builds and the complete helper with the same certificate. The code hashes differed while the designated requirement remained the same certificate fingerprint and Bundle ID; strict verification passed. This checks signing identity continuity, not every future macOS permission decision. Self-signing does not provide Apple notarization or a public distribution identity.

## Permissions after updates

The permission switch and the app's current identity are separate checks. macOS can retain an enabled record for the old build while the new build fails its code requirement. With the earlier ad hoc signing, the designated requirement was tied to the build's code hash, so keeping the same filename and Bundle ID did not preserve identity across code changes. Fixed local signing now keeps the certificate-based identity stable.

On the first transition to a fixed signer, or if permission fails later, quit the helper, remove only its old entry in **Privacy & Security → Device Control and Data Access**, then add the app from its actual installed path and enable it. Older macOS versions may label this category **Accessibility**. Complete any system authentication yourself, reopen the helper, and test the shortcut. Keep the same certificate, Bundle ID, and installed path for future updates.

The guided entry point locates a single installed standalone helper, reveals it in Finder, and tries the system's Accessibility privacy deep link. If the exact pane does not open on your macOS version, select it manually in Privacy & Security:

```sh
zsh tools/open_standalone_permissions.command
zsh tools/open_standalone_permissions.command --app "$HOME/Applications/NaturalKana Helper.app"
```

`--dry-run` prints the chosen app, version, and instructions without opening UI. Ambiguous installations require an explicit `--app` path. The guide validates the standalone Bundle ID and never modifies TCC, reads keys, launches or re-signs the app. An external process's own accessibility permission is not evidence of the helper's permission, so the script does not claim to test it.

The helper already checks its own accessibility trust when starting and checking a sentence, and can ask macOS to show its permission prompt. It cannot silently grant itself access or replace user authentication. Fixed signing addresses identity changes; system policy can still require authentication. Apple's [code-signing identity explanation](https://developer.apple.com/library/archive/technotes/tn2206/_index.html) describes designated requirements and how updates are recognized.

## Behavior

Settings → General offers separate interface and AI explanation language choices (Chinese, English, Japanese, or system language), plus **Open at Login** and **Keyboard shortcuts** customization (moved out of the menu bar menu for a cleaner standalone menu; **Check for Updates…** lives under **Help ▸**). Migration preserves the former explanation language. Explanation language controls reader interpretation, intent comparison notes, and per-suggestion explanations; rewrites stay in the original sentence language. The suggestion card scrolls within its chosen side of the sentence; screen clamping and saved drag offsets cannot push it over the original text.

- Control + Option + J checks an explicit selection, or the sentence around the caret if no text is selected. At the field's end it checks the last sentence. Some editors, such as Typora and other web views, report an empty or partial field value; when that value yields no sentence, the helper tries the selected text and then a copy of the selection, so selecting the sentence first works there. Selection offsets are trusted only when the text they cover matches the field's reported selected text (or a copy of the selection); otherwise the selection itself is checked and replaced, the selection is never moved (the panel is still placed by the reported selection rectangle when it is plausible), and a field known to hold more than the draft is never selected as a whole. Spaces and line breaks around a selection are left out of the check and restored on replacement. The panel is anchored first to `AXBoundsForRange` (falling back to single-character boundary probes for wrapped lines or collapsed carets), then to `AXSelectedTextMarkerRange` / `AXBoundsForTextMarkerRange` across WebKit and Chromium/Electron `AXWebArea` ancestors, then to a small field's frame, and finally to the mouse pointer when the app does not expose text geometry. An optional toggle under **Settings → Advanced** (**Enhanced browser & Electron positioning**) lets the helper request `AXManualAccessibility` on shortcut checks for Chromium and Electron apps that keep their DOM accessibility tree disabled by default.
- Control + Option + Shift + J selects the field's full text and checks it.
- A checked sentence or selection must occupy one line and contain at most 200 characters.
- When the draft is already correct, the panel still opens as a card showing a one-sentence reader interpretation (returned in the same request in the configured AI explanation language), along with any more polite or formal versions (for example Japanese 丁寧語 or written-style English; French and Russian versions keep tu/vous and ты/вы). Casual versions of an already-correct polite sentence are requested only when **Casual versions of correct sentences** is on (off by default); corrections always follow the register setting.
- An optional **What I meant…** entry on the card lets you clarify your intended meaning in Chinese or any familiar language. On demand, it sends one request to compare the draft against your intent, explains the concrete difference in the AI explanation language, and provides target-language rewrites when needed; accepting a rewrite uses the exact same original-text verification and replacement flow.
- Each suggestion has a **?** button; it or Option + the suggestion's number requests a short explanation in the interface language. The explanation is a separate request sent only on demand, cached per suggestion, and counted toward the daily request cap. In quality mode it asks only the primary provider.
- Accepted rewrites are recorded strictly on replacement into `~/Library/Application Support/NaturalKana Helper/history.json` (toggleable under **Settings → General**, on by default). Open **History…** (`⌘Y`) from the menu bar to pick sentences in **Inbox** (`⌘A` to select all, `⌘F` to search, `⌘1–3` to switch tabs, `⌘Z` to undo) and copy an Agent prompt that inspects installed Anki templates (`anki-info`), summarizes mistakes, and creates cards for any language via `nk_history.py add-note` (or custom-column `export-tsv` offline). Clicking **Open in Browser** launches a loopback-only (`127.0.0.1`) web page synced two-way in real time with `history.json` (preserving isolated `<p class="sentence" lang="...">` nodes for optional Yomitan Shift-hover). When a selected item is Japanese and `Lapis` is installed, `add-lapis` is offered as an optional helper; **Yomitan / Yomitan API** (`127.0.0.1:19633`) is completely optional and automatically skipped when unconfigured. Ignoring a sentence keeps it out of **Inbox** even if accepted again until restored; the window updates live when `nk_history.py` writes back created cards. See [ANKI_LAPIS_AGENT.md](ANKI_LAPIS_AGENT.md).
- The panel picks its side once per popup, reserving room for a typical card: below the sentence, or above it near the bottom of the screen. The waiting pill and the card share the edge next to the sentence and the left edge, so the panel does not jump when suggestions arrive. Only a move the helper did not make itself counts as a user drag and is remembered; the helper's own repositioning, including pixel rounding, never changes the saved offset.
- Punctuation is not checked. A candidate never ends with a final mark (。！？.!?…) the draft lacks, punctuation differences are never highlighted, and candidates that differ only in punctuation are dropped; when a rewrite contained only such candidates, the draft counts as needing no change.
- Suggested replacements use the exact original UTF-16 range and verify that its text has not changed.
- AI returns semantic change segments in the same response as each rewrite. The app verifies exact reconstruction, normalization and composed-character boundaries before coloring. When model annotations are missing, malformed, or degenerate, the display falls back to a local word-aware `NLTokenizer` diff (without sending an extra model request) while keeping genuine full-sentence rewrites uncolored. Punctuation and whitespace stay uncolored.
- The helper exposes all six bundled language packs: Japanese, English, Chinese, Korean, French, and Russian.

Automatic segmentation uses macOS NaturalLanguage. Ambiguous abbreviations such as Russian `г.` can require an explicit selection. Language gates are conservative; some short French phrases without the pack's expected signals can be rejected. Language validation does not prove meaning equivalence or grammatical quality.

## Tests

The core test suite covers sentence selection, multilingual highlighting, automatic language routing, prompts, response validation, register ordering, language disabling, and replacement ranges. Tests use fixtures and isolated settings; they do not require a real API key.

Run `python3 -m unittest discover -s tools/tests` for packaging/configuration tests. Signing tests mock identity metadata, including unavailable signers, malformed configurations, explicit ad hoc mode, and deliberate rotation; they do not access private keys.

On the Command Line Tools environment used for this adaptation:

```sh
env DEVELOPER_DIR=/Library/Developer/CommandLineTools \
  CLANG_MODULE_CACHE_PATH="$PWD/.build-local/modules26" \
  SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build-local/modules26" \
  swift test --skip SuggestionCardLayoutTests --disable-sandbox --build-system swiftbuild \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --package-path NaturalSuggestCore \
  --scratch-path .build-local/standalone-build \
  --cache-path .build-local/cache --config-path .build-local/config \
  --security-path .build-local/security \
  -Xswiftc -load-plugin-library \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib \
  -c release --arch arm64
```

Version 2.0.1 was verified with 266 Swift tests in 54 suites and 29 tool tests. For version 1.4, independent local property harnesses additionally exercised 29,216 cases. Live checks use synthetic editor documents or built-in sample sentences and the configured provider; no API key is stored in this repository.

The AppKit hosting-size regression runs separately from main-actor debounce/cancellation tests: use `--skip SuggestionCardLayoutTests` for the core suite, then `--filter SuggestionCardLayoutTests` for the layout suite with the same build arguments. CI runs both groups.

### Typora and CotEditor

Typora can report offsets and selected text that refer to a different paragraph after rendered math or tables. The helper therefore ignores its document-wide AX offsets and AXSelectedText. It copies explicit selections natively. With a caret, it reads the native paragraph and caret prefix through opaque DOM text markers, chooses a sentence locally, and traverses native markers without moving the visible caret. It selects only the final range and verifies a native copy before making a request. Unsupported markers, ambiguous rendering, or a copy mismatch require explicit selection. No sequence of arrow keys is used. Cancel restores the original native caret when the selection has not changed. Typora’s Cmd-L alone is insufficient: it can split `variable.(Non-randomness)` into a parenthetical fragment.

Adopting a suggestion checks the native copy again. Opaque DOM markers may restore a selection only when their text still matches; raw AX offsets and automatic Select All recovery are never used in this path. A changed selection is copied instead of replaced. Ambiguous formatting, multiline table rows, or mismatching native copies require an explicit prose selection. The clipboard is restored after internal copy/paste operations.

CotEditor retains the standard Accessibility text-field path. The regression suite covers English/Japanese sentence boundaries, attached parenthetical notes, trailing paragraph separators, mixed Unicode graphemes, copy mismatches and table-row rejection. Live validation is recorded separately from automated tests.

Replay with [the synthetic editor fixture](fixtures/editor-regression.md). In Typora 1.14.15, the shortcut at the end of the English test sentence replaced only that sentence. The preceding sentence, tables, and formulas remained intact, and the user confirmed the caret no longer jumped. In CotEditor 7.1.3, live English and Japanese checks both replaced only the last sentence.
