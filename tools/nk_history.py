#!/usr/bin/env python3
"""Pure atomic JSON CLI for NaturalKana Helper accepted-rewrite history and Anki cards."""
from __future__ import annotations

import argparse
import contextlib
import datetime as dt
import fcntl
import html
import json
import os
from pathlib import Path
import re
import stat
import tempfile
import urllib.error
import urllib.request

DEFAULT_YOMITAN_URL = "http://127.0.0.1:19633"
DEFAULT_ANKI_URL = "http://127.0.0.1:8765"

BASE_YOMITAN_MARKERS: list[str] = [
    "expression",
    "furigana-plain",
    "reading",
    "audio",
    "glossary",
    "glossary-first",
    "pitch-accent-positions",
    "pitch-accent-categories",
    "frequencies",
    "frequency-harmonic-rank",
]

RP_RE = re.compile(r"<rp\b[^>]*>.*?</rp>", re.IGNORECASE | re.DOTALL)
RUBY_PAIR_RE = re.compile(
    r"<ruby\b[^>]*>\s*([^<]+?)\s*<rt\b[^>]*>\s*([^<]+?)\s*</rt>\s*</ruby>",
    re.IGNORECASE | re.DOTALL,
)
STRAY_RUBY_RE = re.compile(r"</?(?:ruby|rt)\b[^>]*>", re.IGNORECASE)
SINGLE_GLOSSARY_RE = re.compile(r"\{(single-glossary-[A-Za-z0-9_./-]+)\}")


def default_history_path() -> Path:
    env = os.environ.get("NATURALKANA_HISTORY_FILE")
    if env:
        return Path(env).expanduser()
    return Path.home() / "Library" / "Application Support" / "NaturalKana Helper" / "history.json"


def iso_now() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def escape_html(text: str) -> str:
    return html.escape(text, quote=True)


def sanitize_plain_furigana(text: str) -> str:
    """Convert HTML `<ruby>` markup to plain `漢字[かんじ]` bracket furigana."""
    if not text:
        return ""
    cleaned = RP_RE.sub("", text)
    cleaned = RUBY_PAIR_RE.sub(r"\1[\2]", cleaned)
    cleaned = STRAY_RUBY_RE.sub("", cleaned)
    return cleaned.strip()


def sanitize_furigana_fields(fields: dict[str, str]) -> dict[str, str]:
    result = dict(fields)
    for key, value in list(result.items()):
        if key.lower().endswith("furigana") and value:
            result[key] = sanitize_plain_furigana(value)
    return result


def suggested_misc_info_html(entry: dict) -> str:
    lines: list[str] = []
    original = entry.get("originalDraft") or ""
    accepted = entry.get("acceptedText") or ""
    if original and original != accepted:
        lines.append(f"原句：{escape_html(original)}")
    intent = entry.get("userIntent") or ""
    if intent:
        lines.append(f"原意：{escape_html(intent)}")
    diff = entry.get("intentDifference") or ""
    reading = entry.get("draftReading") or ""
    if diff:
        lines.append(f"偏差：{escape_html(diff)}")
    elif reading:
        lines.append(f"原句理解：{escape_html(reading)}")
    explanation = entry.get("explanation") or ""
    if explanation:
        lines.append(f"说明：{escape_html(explanation)}")
    return "<br>".join(lines)


def assert_not_symlink(path: Path) -> None:
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return
    if stat.S_ISLNK(st.st_mode):
        raise RuntimeError(f"Refusing to access symlink path: {path}")


def ensure_secure_dir(directory: Path) -> None:
    assert_not_symlink(directory)
    if not directory.exists():
        directory.mkdir(parents=True, mode=0o700, exist_ok=True)
    else:
        os.chmod(directory, 0o700)
    assert_not_symlink(directory)


@contextlib.contextmanager
def file_lock(history_path: Path, exclusive: bool):
    directory = history_path.parent
    assert_not_symlink(directory)
    if not directory.exists():
        if not exclusive:
            yield
            return
        ensure_secure_dir(directory)
    lock_path = directory / ".history.lock"
    assert_not_symlink(lock_path)
    flags = os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(lock_path, flags, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH)
        try:
            yield
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


def write_atomic(path: Path, payload: bytes, prefix: str = ".history") -> None:
    ensure_secure_dir(path.parent)
    assert_not_symlink(path)
    fd, tmp_name = tempfile.mkstemp(prefix=f"{prefix}.", suffix=".tmp", dir=path.parent)
    tmp_path = Path(tmp_name)
    try:
        os.chmod(tmp_path, 0o600)
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, path)
    except Exception:
        with contextlib.suppress(FileNotFoundError):
            tmp_path.unlink()
        raise


def load_document(history_path: Path) -> dict:
    assert_not_symlink(history_path.parent)
    assert_not_symlink(history_path)
    if not history_path.exists():
        return {"version": 1, "entries": []}
    raw = history_path.read_text(encoding="utf-8")
    if not raw.strip():
        return {"version": 1, "entries": []}
    doc = json.loads(raw)
    if not isinstance(doc, dict) or not isinstance(doc.get("entries"), list):
        raise ValueError("Invalid history.json format")
    return doc


def save_document(history_path: Path, doc: dict) -> None:
    payload = (json.dumps(doc, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode("utf-8")
    write_atomic(history_path, payload, prefix=".history")


def http_post_json(url: str, body: dict, timeout: float = 10.0) -> dict:
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8")
    return json.loads(raw) if raw.strip() else {}


def yomitan_post(base_url: str, endpoint: str, body: dict, timeout: float = 10.0) -> dict:
    return http_post_json(base_url.rstrip("/") + endpoint, body, timeout=timeout)


def anki_invoke(base_url: str, action: str, params: dict | None = None, timeout: float = 10.0):
    payload: dict = {"action": action, "version": 6}
    if params is not None:
        payload["params"] = params
    response = http_post_json(base_url.rstrip("/"), payload, timeout=timeout)
    if response.get("error"):
        raise RuntimeError(f"AnkiConnect error ({action}): {response['error']}")
    return response.get("result")


def discover_single_glossary_marker(base_url: str) -> str | None:
    try:
        data = yomitan_post(base_url, "/ankiCardFormats", {}, timeout=4.0)
    except Exception:
        return None
    match = SINGLE_GLOSSARY_RE.search(json.dumps(data, ensure_ascii=False))
    return match.group(1) if match else None


def perform_yomitan_lookup(
    term: str,
    yomitan_url: str,
    max_entries: int = 3,
    include_media: bool = False,
    tokenize: bool = False,
) -> dict:
    markers = list(BASE_YOMITAN_MARKERS)
    single_marker = discover_single_glossary_marker(yomitan_url)
    if single_marker and single_marker not in markers:
        markers.append(single_marker)
    response = yomitan_post(
        yomitan_url,
        "/ankiFields",
        {
            "text": term,
            "type": "term",
            "markers": markers,
            "maxEntries": max_entries,
            "includeMedia": include_media,
        },
        timeout=15.0,
    )
    sanitized_fields = []
    for row in response.get("fields") or []:
        item = dict(row)
        if "furigana-plain" in item:
            item["furigana-plain"] = sanitize_plain_furigana(str(item["furigana-plain"]))
        sanitized_fields.append(item)
    result: dict = {
        "ok": True,
        "term": term,
        "mainDefinitionMarker": single_marker or "glossary-first",
        "fields": sanitized_fields,
        "audioMedia": response.get("audioMedia") or [],
        "dictionaryMedia": response.get("dictionaryMedia") or [],
    }
    if tokenize:
        try:
            result["tokens"] = yomitan_post(
                yomitan_url,
                "/tokenize",
                {"text": term, "scanLength": 16},
                timeout=10.0,
            )
        except Exception as exc:
            result["tokenizeError"] = str(exc)
    return result


def print_json(data: object) -> None:
    print(json.dumps(data, ensure_ascii=False, indent=2))


def normalize_status(value: str) -> str:
    return "skipped" if value == "ignored" else value


def find_entry_or_error(doc: dict, entry_id: str) -> tuple[int, dict]:
    for idx, entry in enumerate(doc.get("entries", [])):
        if entry.get("id") == entry_id:
            return idx, entry
    raise KeyError(f"History entry not found: {entry_id}")


def cmd_list(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    with file_lock(history_path, exclusive=False):
        doc = load_document(history_path)
    all_entries = doc.get("entries", [])
    requested_ids = [part.strip() for part in (args.ids or "").split(",") if part.strip()]
    if requested_ids:
        by_id = {str(e.get("id")): e for e in all_entries}
        entries = [by_id[eid] for eid in requested_ids if eid in by_id]
        raw_status = args.status if args.status is not None else "all"
    else:
        entries = all_entries
        raw_status = args.status if args.status is not None else "pending"
    status = normalize_status(raw_status)
    if status != "all":
        entries = [e for e in entries if (e.get("cardStatus") or "pending") == status]
    if args.lang:
        entries = [e for e in entries if e.get("language") == args.lang]
    if args.limit and args.limit > 0:
        entries = entries[: args.limit]
    enriched = []
    for entry in entries:
        item = dict(entry)
        item["suggestedMiscInfoHTML"] = suggested_misc_info_html(entry)
        enriched.append(item)
    print_json({"ok": True, "file": str(history_path), "count": len(enriched), "entries": enriched})
    return 0


def cmd_mark(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    ids = [part.strip() for part in str(args.id).split(",") if part.strip()]
    if not ids:
        print_json({"ok": False, "error": "entry_not_found", "detail": "No entry ID provided"})
        return 1
    normalized_status = normalize_status(args.status)
    updated: list[dict] = []
    with file_lock(history_path, exclusive=True):
        doc = load_document(history_path)
        now = iso_now()
        for target_id in ids:
            try:
                idx, entry = find_entry_or_error(doc, target_id)
            except KeyError as exc:
                print_json({"ok": False, "error": "entry_not_found", "detail": str(exc)})
                return 1
            entry["cardStatus"] = normalized_status
            if args.anki_note_id is not None:
                entry["ankiNoteID"] = args.anki_note_id
            if args.note is not None:
                entry["note"] = args.note
            if normalized_status == "created":
                entry["exportedAt"] = now
            doc["entries"][idx] = entry
            updated.append(entry)
        save_document(history_path, doc)
    print_json({"ok": True, "entry": updated[0], "entries": updated, "count": len(updated)})
    return 0


def cmd_anki_info(args: argparse.Namespace) -> int:
    try:
        version = anki_invoke(args.anki_url, "version")
        decks = anki_invoke(args.anki_url, "deckNames")
        models = anki_invoke(args.anki_url, "modelNames")
        all_model_fields: dict[str, list[str]] = {}
        if isinstance(models, list) and models:
            try:
                batch = anki_invoke(
                    args.anki_url,
                    "multi",
                    {"actions": [{"action": "modelFieldNames", "params": {"modelName": m}} for m in models]},
                )
                if isinstance(batch, list) and len(batch) == len(models):
                    for m, result in zip(models, batch):
                        if isinstance(result, list):
                            all_model_fields[m] = result
            except Exception:
                all_model_fields = {}
            if len(all_model_fields) != len(models):
                all_model_fields = {
                    m: anki_invoke(args.anki_url, "modelFieldNames", {"modelName": m})
                    for m in models
                }
        print_json(
            {
                "ok": True,
                "url": args.anki_url,
                "version": version,
                "decks": decks,
                "models": models,
                "modelFields": all_model_fields,
            }
        )
        return 0
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        print_json(
            {
                "ok": False,
                "error": "ankiconnect_unreachable",
                "url": args.anki_url,
                "detail": str(exc),
                "hint": "Open Anki with AnkiConnect installed (default 127.0.0.1:8765), or use `export-tsv`.",
            }
        )
        return 1
    except Exception as exc:
        print_json({"ok": False, "error": "anki_info_failed", "detail": str(exc)})
        return 1


def cmd_yomitan_lookup(args: argparse.Namespace) -> int:
    try:
        result = perform_yomitan_lookup(
            term=args.term,
            yomitan_url=args.yomitan_url,
            max_entries=args.max_entries,
            include_media=args.include_media,
            tokenize=args.tokenize,
        )
        print_json(result)
        return 0
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        print_json(
            {
                "ok": False,
                "error": "yomitan_api_unreachable",
                "optional": True,
                "url": args.yomitan_url,
                "detail": str(exc),
                "hint": "Yomitan API is optional. Skip yomitan-lookup and fill Anki fields directly via add-note.",
            }
        )
        return 1
    except Exception as exc:
        print_json({"ok": False, "error": "yomitan_lookup_failed", "detail": str(exc)})
        return 1


def cmd_add_note(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    try:
        raw_fields = json.loads(args.fields_json)
        if not isinstance(raw_fields, dict) or not raw_fields:
            raise ValueError("--fields-json must be a non-empty JSON object")
    except Exception as exc:
        print_json({"ok": False, "error": "invalid_fields_json", "detail": str(exc)})
        return 1

    media_items: list[dict] = []
    if args.media_json:
        try:
            raw_media = json.loads(args.media_json)
            if not isinstance(raw_media, list):
                raise ValueError("--media-json must be a JSON array of {filename, data}")
            for item in raw_media:
                if isinstance(item, dict) and item.get("filename") and item.get("data"):
                    media_items.append({"filename": str(item["filename"]), "data": str(item["data"])})
        except Exception as exc:
            print_json({"ok": False, "error": "invalid_media_json", "detail": str(exc)})
            return 1

    with file_lock(history_path, exclusive=False):
        doc = load_document(history_path)
        try:
            find_entry_or_error(doc, args.id)
        except KeyError as exc:
            print_json({"ok": False, "error": "entry_not_found", "detail": str(exc)})
            return 1

    fields = sanitize_furigana_fields({str(k): ("" if v is None else str(v)) for k, v in raw_fields.items()})
    tags = [t.strip() for t in (args.tags or "").split(",") if t.strip()]
    note_payload = {
        "deckName": args.deck,
        "modelName": args.model,
        "fields": fields,
        "tags": tags,
        "options": {"allowDuplicate": bool(args.allow_duplicate)},
    }

    if args.dry_run:
        print_json({"ok": True, "dryRun": True, "entryId": args.id, "note": note_payload, "mediaCount": len(media_items)})
        return 0

    try:
        anki_invoke(args.anki_url, "createDeck", {"deck": args.deck})
        model_fields = anki_invoke(args.anki_url, "modelFieldNames", {"modelName": args.model})
        if isinstance(model_fields, list) and model_fields:
            unknown = [k for k in fields.keys() if k not in model_fields]
            if unknown:
                print_json(
                    {
                        "ok": False,
                        "error": "invalid_model_fields",
                        "model": args.model,
                        "unknownFields": unknown,
                        "expectedFields": model_fields,
                    }
                )
                return 1
            if not any(v.strip() for k, v in fields.items() if k in model_fields):
                print_json(
                    {
                        "ok": False,
                        "error": "empty_model_fields",
                        "model": args.model,
                        "expectedFields": model_fields,
                    }
                )
                return 1
            note_payload["fields"] = {name: fields.get(name, "") for name in model_fields}
        for media in media_items:
            anki_invoke(args.anki_url, "storeMediaFile", media)
        note_id = anki_invoke(args.anki_url, "addNote", {"note": note_payload})
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        print_json({"ok": False, "error": "ankiconnect_unreachable", "url": args.anki_url, "detail": str(exc)})
        return 1
    except Exception as exc:
        print_json({"ok": False, "error": "anki_add_failed", "detail": str(exc)})
        return 1

    with file_lock(history_path, exclusive=True):
        doc = load_document(history_path)
        idx, current = find_entry_or_error(doc, args.id)
        current["cardStatus"] = "created"
        current["ankiNoteID"] = int(note_id)
        current["ankiModel"] = args.model
        current["ankiDeck"] = args.deck
        current["exportedAt"] = iso_now()
        if args.note is not None:
            current["note"] = args.note
        doc["entries"][idx] = current
        save_document(history_path, doc)

    print_json(
        {
            "ok": True,
            "entryId": args.id,
            "ankiNoteID": int(note_id),
            "model": args.model,
            "deck": args.deck,
            "fields": note_payload["fields"],
        }
    )
    return 0


def sanitize_tsv_cell(value: str) -> str:
    return value.replace("\t", " ").replace("\r\n", "<br>").replace("\n", "<br>").replace("\r", "<br>")


def cmd_export_tsv(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    explicit_order = [f.strip() for f in (args.fields_order or "").split(",") if f.strip()]
    rows_to_write: list[tuple[str | None, dict[str, str], str]] = []
    field_order = list(explicit_order)

    if args.notes_json:
        try:
            raw_notes = json.loads(args.notes_json)
            if not isinstance(raw_notes, list):
                raise ValueError("--notes-json must be a JSON array")
        except Exception as exc:
            print_json({"ok": False, "error": "invalid_notes_json", "detail": str(exc)})
            return 1
        for item in raw_notes:
            if not isinstance(item, dict):
                continue
            raw_fields = item.get("fields") if isinstance(item.get("fields"), dict) else item
            cleaned = sanitize_furigana_fields({str(k): ("" if v is None else str(v)) for k, v in raw_fields.items()})
            if not field_order:
                field_order = list(cleaned.keys())
            tags = item.get("tags") or args.tags
            if isinstance(tags, list):
                tags_str = " ".join(str(t).strip() for t in tags if str(t).strip())
            else:
                tags_str = " ".join(t.strip() for t in str(tags).split(",") if t.strip())
            rows_to_write.append((item.get("id"), cleaned, tags_str))
    else:
        with file_lock(history_path, exclusive=False):
            doc = load_document(history_path)
        entries = doc.get("entries", [])
        status = normalize_status(args.status)
        if status != "all":
            entries = [e for e in entries if (e.get("cardStatus") or "pending") == status]
        if not field_order:
            field_order = ["Front", "Back"]
        tags_str = " ".join(t.strip() for t in (args.tags or "").split(",") if t.strip())
        for entry in entries:
            front = str(entry.get("originalDraft") or "")
            sentence = str(entry.get("highlightedSentenceHTML") or escape_html(str(entry.get("acceptedText") or "")))
            misc = suggested_misc_info_html(entry)
            back = f"{sentence}<br>{misc}" if misc else sentence
            rows_to_write.append((entry.get("id"), {"Front": front, "Back": back}, tags_str))

    header_lines = ["#separator:tab", "#html:true", f"#notetype:{args.model}"]
    if args.deck:
        header_lines.append(f"#deck:{args.deck}")
    header_lines.append(f"#tags column:{len(field_order) + 1}")

    body_lines = []
    for _, fields, tags_str in rows_to_write:
        cols = [sanitize_tsv_cell(fields.get(name, "")) for name in field_order]
        cols.append(sanitize_tsv_cell(tags_str))
        body_lines.append("\t".join(cols))

    output_path = Path(args.output).expanduser()
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text("\n".join(header_lines + body_lines) + "\n", encoding="utf-8")

    if args.mark_created:
        exported_ids = {eid for eid, _, _ in rows_to_write if eid}
        if exported_ids:
            with file_lock(history_path, exclusive=True):
                doc = load_document(history_path)
                now = iso_now()
                for entry in doc.get("entries", []):
                    if entry.get("id") in exported_ids:
                        entry["cardStatus"] = "created"
                        entry["ankiModel"] = args.model
                        if args.deck:
                            entry["ankiDeck"] = args.deck
                        entry["exportedAt"] = now
                save_document(history_path, doc)

    print_json({"ok": True, "output": str(output_path), "count": len(rows_to_write), "fieldsOrder": field_order})
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="NaturalKana Helper history and Anki JSON CLI")
    parser.add_argument("--file", default=str(default_history_path()), help="Path to history.json")
    sub = parser.add_subparsers(dest="command", required=True)

    p_list = sub.add_parser("list", help="List history entries as JSON")
    p_list.add_argument("--status", choices=["pending", "created", "skipped", "ignored", "all"], default=None)
    p_list.add_argument("--ids", default=None, help="Comma-separated entry IDs to return in order")
    p_list.add_argument("--lang", default=None)
    p_list.add_argument("--limit", type=int, default=0)
    p_list.set_defaults(func=cmd_list)

    p_mark = sub.add_parser("mark", help="Update entry card status in history.json")
    p_mark.add_argument("--id", required=True, help="Entry ID or comma-separated entry IDs")
    p_mark.add_argument("--status", choices=["pending", "created", "skipped", "ignored"], required=True)
    p_mark.add_argument("--anki-note-id", type=int, default=None)
    p_mark.add_argument("--note", default=None)
    p_mark.set_defaults(func=cmd_mark)

    p_info = sub.add_parser("anki-info", help="Query AnkiConnect decks, note types, and fields")
    p_info.add_argument("--anki-url", default=DEFAULT_ANKI_URL)
    p_info.set_defaults(func=cmd_anki_info)

    p_lookup = sub.add_parser("yomitan-lookup", help="Optional: query local Yomitan API (/ankiFields, optional /tokenize)")
    p_lookup.add_argument("term")
    p_lookup.add_argument("--yomitan-url", default=DEFAULT_YOMITAN_URL)
    p_lookup.add_argument("--max-entries", type=int, default=3)
    p_lookup.add_argument("--include-media", action="store_true")
    p_lookup.add_argument("--tokenize", action="store_true")
    p_lookup.set_defaults(func=cmd_yomitan_lookup)

    p_add_note = sub.add_parser("add-note", help="Create an Anki note using any note type and mark history created")
    p_add_note.add_argument("--id", required=True)
    p_add_note.add_argument("--deck", required=True)
    p_add_note.add_argument("--model", required=True)
    p_add_note.add_argument("--fields-json", required=True)
    p_add_note.add_argument("--media-json", default=None, help="Optional JSON array of {filename, data} for storeMediaFile")
    p_add_note.add_argument("--note", default=None)
    p_add_note.add_argument("--anki-url", default=DEFAULT_ANKI_URL)
    p_add_note.add_argument("--tags", default="NaturalKana")
    p_add_note.add_argument("--allow-duplicate", action="store_true")
    p_add_note.add_argument("--dry-run", action="store_true")
    p_add_note.set_defaults(func=cmd_add_note)

    p_tsv = sub.add_parser("export-tsv", help="Export Anki TSV with custom or inferred column order")
    p_tsv.add_argument("--output", required=True)
    p_tsv.add_argument("--deck", default=None)
    p_tsv.add_argument("--model", default="Basic")
    p_tsv.add_argument("--fields-order", default=None, help="Comma-separated column names")
    p_tsv.add_argument("--status", choices=["pending", "created", "skipped", "ignored", "all"], default="pending")
    p_tsv.add_argument("--notes-json", default=None)
    p_tsv.add_argument("--tags", default="NaturalKana")
    p_tsv.add_argument("--mark-created", action="store_true")
    p_tsv.set_defaults(func=cmd_export_tsv)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
