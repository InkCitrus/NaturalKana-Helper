# History & Anki Agent Card Guide (with Optional Lapis & Yomitan)

NaturalKana Helper records **only accepted rewrites** (when you adopt/replace a suggestion) into a local UTF-8 JSON file at:

```text
~/Library/Application Support/NaturalKana Helper/history.json
```

Both the menu-bar app and `nk_history.py` (bundled inside `NaturalKana Helper.app/Contents/Resources/nk_history.py` and in `tools/nk_history.py`) coordinate access with `flock` advisory locking on `.history.lock` and atomic `0600` renames, so an external AI Agent can read and update card statuses safely while the app is running.

## Quick Start

1. Open the menu-bar icon → **History…** (`⌘Y`).
2. In **Inbox** (`待挑选`), click sentences you want to turn into Anki cards (or press `⌘A` to select all visible). Use **Ignore** (`已忽略`) for sentences you never want to see again — ignored sentences stay out of **Inbox** even if accepted again until restored.
3. Click **Copy Agent Prompt (N)** and paste it to your AI Agent. The Agent inspects your installed Anki note types via `anki-info` (never assuming a single fixed template), summarizes why each mistake happened, and creates cards for any language (English, Japanese, Chinese, Korean, French, Russian):
   - **Grammar / collocation / phrasing mistakes (any language)** → `Basic`, `Cloze`, or your custom grammar/sentence note types via `add-note`
   - **Vocabulary / idioms (any language)** → any matching vocabulary, `Basic`, or `Cloze` note type via `add-note`
   - **Optional Japanese `Lapis` helper** → only when the selected entry is Japanese and `Lapis` exists in `anki-info`, `add-lapis` can fill the 22 `donkuri/lapis` fields (with optional Yomitan API `127.0.0.1:19633` enrichment that skips gracefully if unconfigured)
4. **Open in Browser (Live Two-Way Sync + Optional Yomitan)**: Click **Open in Browser** to launch a loopback-only (`127.0.0.1`) web view backed directly by `history.json`. It mirrors the desktop 3-tab selection (`Inbox` / `Added` / `Ignored`), Agent prompt copy, delete/clear confirmations, and `⌘Z` undo 1-to-1. Marking sentences **Added** / **Inbox**, **Ignore** / **Restore**, or **Delete** syncs immediately in both directions with the macOS **History** window and `nk_history.py`, while keeping every sentence inside an isolated `<p class="sentence" lang="...">` node so Yomitan Shift-hover captures clean `{sentence}` text without metadata. (Static offline HTML via `nk_history.py yomitan-page` falls back to `localStorage`.)

## CLI Reference (`nk_history.py`)

Pure Python 3 standard library — no extra packages required.

```sh
python3 tools/nk_history.py schema
python3 tools/nk_history.py list --ids <id1,id2>
python3 tools/nk_history.py list --status pending
python3 tools/nk_history.py anki-info
python3 tools/nk_history.py add-note --id <entry-id> --deck "Japanese::Grammar" --model "Basic" --fields-json '{"Front":"...","Back":"..."}' --note "summary"
python3 tools/nk_history.py yomitan-lookup "気がする" --include-media --tokenize
python3 tools/nk_history.py add-lapis --id <entry-id> --deck "Japanese::Mining" --use-yomitan --target-surface "気がする"
python3 tools/nk_history.py export-tsv --output cards.tsv --model "Basic" --fields-order "Front,Back" --notes-json '[...]'
python3 tools/nk_history.py yomitan-page --status pending --open
python3 tools/nk_history.py mark --id <id1,id2> --status ignored --note "Already known"
```

`--status ignored` is accepted as an alias for `skipped` in `list`, `export-tsv`, `yomitan-page`, and `mark` (stored as `"skipped"` in `history.json`). `mark --id` accepts comma-separated IDs. Pass `--file /path/to/history.json` (or `NATURALKANA_HISTORY_FILE`) to target a custom file.

## Official 22 `donkuri/lapis` Fields

In canonical order:

1. `Expression`
2. `ExpressionFurigana` — **Plain bracket format only** (`漢字[かんじ]`). The CLI and Swift store automatically convert `<ruby>` HTML tags to plain brackets so Lapis pitch graphs never break.
3. `ExpressionReading`
4. `ExpressionAudio`
5. `SelectionText`
6. `MainDefinition` — Uses Yomitan's configured `single-glossary-*` marker if discovered via `/ankiCardFormats`, falling back to `glossary-first`.
7. `DefinitionPicture`
8. `Sentence` — Changed or targeted expressions are wrapped in `<b>...</b>`.
9. `SentenceFurigana` — Kept empty by default (matching Lapis/AJT Japanese guidance so `<b>` bolding is preserved).
10. `SentenceAudio`
11. `Picture`
12. `Glossary`
13. `Hint`
14. `IsWordAndSentenceCard`
15. `IsClickCard`
16. `IsSentenceCard`
17. `IsAudioCard`
18. `PitchPosition`
19. `PitchCategories`
20. `Frequency`
21. `FreqSort`
22. `MiscInfo` — Defaults to `<br>`-joined original draft, intent/reading contrast, and explanation (HTML-escaped).

### Card Selector Rule

Set **at most one** of `IsWordAndSentenceCard`, `IsClickCard`, `IsSentenceCard`, `IsAudioCard` to `"x"`. Both `LapisCardFields.normalized()` and `nk_history.py` enforce this automatically.

## Optional Yomitan API & AnkiConnect

- **Yomitan API** (`http://127.0.0.1:19633`, **completely optional**): Zero Yomitan setup is required for Agent card creation. If you already use Yomitan for Japanese mining and turn on **Settings → General → Enable Yomitan API**, `yomitan-lookup` queries `/ankiCardFormats`, `/ankiFields`, and optionally `/tokenize`. If Yomitan API is not installed or not running, `yomitan-lookup` prints structured JSON (`"error": "yomitan_api_unreachable"`, `"optional": true`) with a non-blocking hint, and `add-lapis --use-yomitan` skips enrichment automatically (pass `--require-yomitan` only if you want it to fail hard).
- **AnkiConnect** (`http://127.0.0.1:8765`): `add-note` (recommended for any language and any installed note type) and optional `add-lapis` validate/filter fields via `modelFieldNames`, create missing decks, upload any audio/dictionary media via `storeMediaFile`, call `addNote`, and mark the entry `created` with its `ankiNoteID`, `ankiModel`, and `ankiDeck`.
- **Offline fallback**: Use `export-tsv --model <Model> --fields-order "<f1,f2,...>" --notes-json '[...]'` to produce an Anki 2.1.54+ TSV file for any note type (defaults to the 22 `Lapis` fields when `--fields-order` is omitted).
