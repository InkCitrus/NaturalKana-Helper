## Summary

<!-- Describe what changed and why. -->

## Type of Change

- [ ] Bug fix
- [ ] New feature / enhancement
- [ ] UI / UX refinement
- [ ] Documentation / repository maintenance

## Checklist

- [ ] `swift test --package-path NaturalSuggestCore --skip SuggestionCardLayoutTests` passes
- [ ] `swift test --package-path NaturalSuggestCore --filter SuggestionCardLayoutTests` passes
- [ ] `python3 -m unittest discover -s tools/tests` passes
- [ ] `python3 tools/check_public_source.py` reports `0 findings` (no secrets, local configs, or personal paths)
- [ ] Any new `UIText.t(...)` keys include `"en"` and `"ja"` entries with matching `%@` placeholders in `ui_strings.json`
- [ ] UI changes verified in Light & Dark modes (attach screenshots if helpful)
