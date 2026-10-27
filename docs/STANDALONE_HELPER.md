# Standalone macOS polishing helper

NaturalKana Helper is an independently maintained macOS polishing helper derived from NaturalKana. It retains upstream Git history, the original license, third-party notices, and bundled language resources. See [maintenance](MAINTENANCE.md), [changelog](../CHANGELOG.md), and [provenance](UPSTREAM.md).

Upstream: https://github.com/cyber917/NaturalKana

Adaptation baseline: `9edd364d502d8344d581d7602efc8ec98a199491`.

## Branch and remotes

- `standalone-helper` is this derivative's maintenance branch.
- `origin` points to the private [InkCitrus/NaturalKana-Helper](https://github.com/InkCitrus/NaturalKana-Helper) repository; `upstream` points to NaturalKana.
- Keep generic provider, sentence-selection, and highlighting fixes separate from standalone packaging commits so they can be proposed upstream independently.

## Build

Run `bash tools/build_standalone_helper.sh` from this repository. The verified environment is Command Line Tools Swift 6.4 with the macOS 26.5 SDK. This local build targets arm64; it does not require the full Xcode application or an Apple developer account.

Output defaults to `.build-local/standalone/NaturalKana Helper.app`. `NATURALKANA_HELPER_OUT` selects another staging directory. Keep one installed application and remove the staging application after installation.

The app uses bundle ID `com.inkorange.naturalkana.helper.standalone` and a standalone settings window that does not require the input method. It retains the existing `NaturalKana` defaults suite and ordinary macOS Keychain service for saved preferences and keys. It runs in the menu bar. The build includes its icon and license resources.

The current build uses ad hoc signing. Code changes change its signing identity, so macOS may require the installed app to be removed and re-added under Privacy & Security → Device Control and Data Access. This system action may require the user's own authentication.

## Behavior

- Control + Option + J checks an explicit selection, or the sentence around the caret if no text is selected. At the field's end it checks the last sentence.
- Control + Option + Shift + J selects the field's full text and checks it.
- A checked sentence or selection must occupy one line and contain at most 200 characters.
- Each suggestion has a **?** button; it or Option + the suggestion's number requests a short explanation in the interface language. The explanation is a separate request sent only on demand, cached per suggestion, and counted toward the daily request cap. In quality mode it asks only the primary provider.
- Suggested replacements use the exact original UTF-16 range and verify that its text has not changed.
- English, French, Russian, and Korean changes highlight complete words; Japanese and Chinese retain grapheme-level changes. Script boundaries, accents, contractions, and composed characters are preserved.
- The helper exposes all six bundled language packs: Japanese, English, Chinese, Korean, French, and Russian.

Automatic segmentation uses macOS NaturalLanguage. Ambiguous abbreviations such as Russian `г.` can require an explicit selection. Language gates are conservative; some short French phrases without the pack's expected signals can be rejected. Language validation does not prove meaning equivalence or grammatical quality.

## Tests

The core test suite covers sentence selection, multilingual highlighting, automatic language routing, prompts, response validation, register ordering, language disabling, and replacement ranges. Tests use fixtures and isolated settings; they do not require a real API key.

On the Command Line Tools environment used for this adaptation:

```sh
env DEVELOPER_DIR=/Library/Developer/CommandLineTools \
  CLANG_MODULE_CACHE_PATH="$PWD/.build-local/modules26" \
  SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build-local/modules26" \
  swift test --disable-sandbox --build-system swiftbuild \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --package-path NaturalSuggestCore \
  --scratch-path .build-local/standalone-build \
  --cache-path .build-local/cache --config-path .build-local/config \
  --security-path .build-local/security \
  -Xswiftc -load-plugin-library \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib \
  -c release --arch arm64
```

Version 1.5 was verified with 229 tests in 46 suites. For version 1.4, independent local property harnesses additionally exercised 29,216 cases. Live checks used only the app's built-in sample sentences and its configured provider; no API key is stored in this repository.
