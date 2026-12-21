# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `2.0.x` | Yes |
| `< 2.0.0` | No (please upgrade to the latest release) |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report security issues privately through **GitHub Private Vulnerability Reporting**:

- https://github.com/InkCitrus/NaturalKana-Helper/security/advisories/new

Include as much detail as possible (affected version, macOS version, reproduction steps, and potential impact). Please remove any API keys or private text samples before submitting.

## Security Design Summary

NaturalKana Helper is designed to minimize attack surface and keep user data on-device:

- **No telemetry or backend**: Checked sentences (up to 200 characters), phrasing preferences, and matching lexicon entries are sent directly to the model endpoint you configure.
- **API key storage**: Standalone builds default to a device-bound AES-256-GCM encrypted file (`~/Library/Application Support/NaturalKana Helper/credentials.enc`) derived via `HKDF-SHA256` from the Mac's hardware UUID, UID, and a per-write 32-byte salt (`0700` directory, `0600` file, excluded from backups, symlinks rejected). Users may switch to macOS Keychain under **Settings → Provider**.
- **Rewrite history storage**: `~/Library/Application Support/NaturalKana Helper/history.json` uses `flock` advisory locking, atomic `0600` renames, and symlink rejection.
- **Browser sync server (`Open in Browser`)**: Binds strictly to `127.0.0.1` on an ephemeral port, enforces `Host` and `Origin` checks against DNS rebinding/CSRF, generates a 32-byte random session token (`SecRandomCopyBytes`), and authenticates requests with `HttpOnly; SameSite=Strict` cookies and constant-time `X-NK-Token` verification.
- **Safe text replacement**: Re-verifies exact original UTF-16 text/selection content before applying any suggestion.
- **Zero bundled third-party runtimes**: Uses Apple system frameworks and the Python 3 standard library (`nk_history.py`) only.
