#!/usr/bin/env python3
"""Resolve a pinned local signing identity without reading or exporting private keys."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
IDENTITY_ENV = "NATURALKANA_SIGN_IDENTITY"


class SigningError(Exception):
    pass


def fingerprint(value):
    if not isinstance(value, str) or re.fullmatch(r"[0-9a-fA-F]{40}", value) is None:
        raise SigningError("Use the exact 40-character SHA-1 code-signing identity fingerprint, not a certificate name.")
    return value.upper()


def config_path(root):
    return Path(root) / "Config" / "LocalSigning.json"


def read_config(path):
    if path.is_symlink():
        raise SigningError("The signing configuration must be a regular local file, not a symbolic link.")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise SigningError("No fixed signing identity configured. Create a Code Signing certificate, then run tools/standalone_signing.py --configure SHA1. Ad hoc signing requires an explicit NATURALKANA_SIGN_IDENTITY=-.")
    except (OSError, ValueError):
        raise SigningError("Cannot read Config/LocalSigning.json; fix it explicitly instead of falling back to ad hoc signing.")
    if not isinstance(data, dict) or set(data) != {"identity_sha1"}:
        raise SigningError("Config/LocalSigning.json must contain only identity_sha1.")
    return fingerprint(data["identity_sha1"])


def available_identities():
    try:
        result = subprocess.run(
            ["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"],
            capture_output=True, text=True, check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        raise SigningError("Cannot list valid signing identities. Check the login keychain; no private key is exported by this command.")
    return {item.upper() for item in re.findall(r'^\s*\d+\)\s+([0-9a-fA-F]{40})\s+"', result.stdout, re.MULTILINE)}


def require_available(identity, identities=None):
    if identity not in (available_identities() if identities is None else identities):
        raise SigningError("The pinned signing identity is unavailable or not valid for code signing. Restore its certificate/private key or fix its Code Signing trust. No ad hoc fallback was used.")


def resolve_identity(root=ROOT, environ=None, identities=None):
    environ = os.environ if environ is None else environ
    if IDENTITY_ENV in environ:
        explicit = environ[IDENTITY_ENV]
        if explicit == "-":
            return "-"
        identity = fingerprint(explicit)
    else:
        identity = read_config(config_path(root))
    require_available(identity, identities)
    return identity


def configure_identity(root, identity, identities=None, replace=False):
    identity = fingerprint(identity)
    require_available(identity, identities)
    destination = config_path(root)
    if destination.is_symlink():
        raise SigningError("Refusing to replace a symbolic-link signing configuration.")
    if destination.exists() and not replace and read_config(destination) != identity:
        raise SigningError("Another identity is already pinned. Use --replace only when deliberately rotating the signer; reauthorization may be required.")
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=str(destination.parent), prefix=".LocalSigning.", delete=False) as stream:
            temporary = Path(stream.name)
            os.chmod(temporary, 0o600)
            json.dump({"identity_sha1": identity}, stream, indent=2)
            stream.write("\n")
        os.replace(str(temporary), str(destination))
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()
    return destination


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT, help=argparse.SUPPRESS)
    parser.add_argument("--configure", metavar="SHA1", help="pin an existing valid signing identity in ignored local configuration")
    parser.add_argument("--replace", action="store_true", help="deliberately replace an existing pin")
    args = parser.parse_args(argv)
    if args.replace and args.configure is None:
        parser.error("--replace requires --configure")
    try:
        if args.configure is not None:
            configure_identity(args.root, args.configure, replace=args.replace)
            print("Pinned the signing identity in Config/LocalSigning.json. No private key was exported.")
        else:
            identity = resolve_identity(args.root)
            if identity == "-":
                print("Explicit ad hoc mode: code identity changes may require permission repair after updates.", file=sys.stderr)
            print(identity)
        return 0
    except SigningError as error:
        print("Signing configuration error: " + str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
