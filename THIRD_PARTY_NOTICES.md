# Third-Party Notices

**NaturalKana Helper** is distributed under the root [MIT License](LICENSE).

## Runtime Dependencies

The standalone macOS app (`NaturalKana Helper.app`) has **no bundled third-party libraries, embedded model weights, or external dictionary datasets**:

- **Swift application & core modules**: Apple macOS system frameworks only (`AppKit`, `ApplicationServices`, `Carbon`, `Combine`, `CoreGraphics`, `CryptoKit`, `Foundation`, `IOKit`, `NaturalLanguage`, `OSLog`, `Security`, `ServiceManagement`, `SwiftUI`, `UniformTypeIdentifiers`).
- **Bundled `nk_history.py` CLI**: Python 3 standard library only.
- **Bundled resources**: Six language prompt packs and MIT-licensed reference lexicons under `NaturalSuggestCore/Sources/NaturalSuggestCore/Resources/Languages`, plus UI translations in `ui_strings.json`.

Optional local integrations (**AnkiConnect** and **Yomitan / Yomitan API**) are separate user-installed applications accessed over loopback HTTP (`127.0.0.1`) only on demand. They are not bundled or redistributed with NaturalKana Helper.

## Upstream MIT Provenance

NaturalKana Helper is independently maintained from the menu-bar helper in [cyber917/NaturalKana](https://github.com/cyber917/NaturalKana) (`Copyright (c) 2026 NaturalKana contributors`, MIT License preserved in [LICENSE](LICENSE)), which originated from [azooKey](https://github.com/azooKey/azooKey) and [azooKey-Desktop](https://github.com/azooKey/azooKey-Desktop).

Their MIT license notices are preserved verbatim:

- `licenses/azooKey-ios.txt` — [azooKey](https://github.com/azooKey/azooKey) (MIT)
- `licenses/azooKey-Desktop.txt` — [azooKey-Desktop](https://github.com/azooKey/azooKey-Desktop) (MIT)

Full upstream Git history remains preserved in this repository (see [docs/UPSTREAM.md](docs/UPSTREAM.md)). Removed upstream multi-platform files, patches, and offline mobile-keyboard lexicons are no longer part of the active tree or distributed app bundle.
