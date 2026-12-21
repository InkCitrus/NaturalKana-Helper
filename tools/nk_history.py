#!/usr/bin/env python3
"""Agent-friendly CLI for NaturalKana Helper accepted-rewrite history and Anki cards (with optional Lapis & Yomitan helpers)."""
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
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import webbrowser

DEFAULT_YOMITAN_URL = "http://127.0.0.1:19633"
DEFAULT_ANKI_URL = "http://127.0.0.1:8765"

LAPIS_FIELDS: list[str] = [
    "Expression",
    "ExpressionFurigana",
    "ExpressionReading",
    "ExpressionAudio",
    "SelectionText",
    "MainDefinition",
    "DefinitionPicture",
    "Sentence",
    "SentenceFurigana",
    "SentenceAudio",
    "Picture",
    "Glossary",
    "Hint",
    "IsWordAndSentenceCard",
    "IsClickCard",
    "IsSentenceCard",
    "IsAudioCard",
    "PitchPosition",
    "PitchCategories",
    "Frequency",
    "FreqSort",
    "MiscInfo",
]

LAPIS_CARD_SELECTORS: list[str] = [
    "IsWordAndSentenceCard",
    "IsClickCard",
    "IsSentenceCard",
    "IsAudioCard",
]

CARD_TYPE_TO_FIELD: dict[str, str | None] = {
    "vocab": None,
    "word_and_sentence": "IsWordAndSentenceCard",
    "click": "IsClickCard",
    "sentence": "IsSentenceCard",
    "audio": "IsAudioCard",
}

HTML_LANG_MAP: dict[str, str] = {
    "japanese": "ja",
    "english": "en",
    "chinese": "zh-CN",
    "korean": "ko",
    "french": "fr",
    "russian": "ru",
}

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
    """Convert HTML `<ruby>` markup to plain `漢字[かんじ]` format required by Lapis `ExpressionFurigana`."""
    if not text:
        return ""
    cleaned = RP_RE.sub("", text)
    cleaned = RUBY_PAIR_RE.sub(r"\1[\2]", cleaned)
    cleaned = STRAY_RUBY_RE.sub("", cleaned)
    return cleaned.strip()


def normalize_lapis_fields(raw_fields: dict[str, str], card_type: str | None = None) -> dict[str, str]:
    fields = {name: "" for name in LAPIS_FIELDS}
    for key, value in raw_fields.items():
        if key in fields and value is not None:
            fields[key] = str(value)
    fields["ExpressionFurigana"] = sanitize_plain_furigana(fields["ExpressionFurigana"])
    if card_type is not None:
        for selector in LAPIS_CARD_SELECTORS:
            fields[selector] = ""
        target = CARD_TYPE_TO_FIELD.get(card_type)
        if target:
            fields[target] = "x"
    else:
        chosen: str | None = None
        for selector in LAPIS_CARD_SELECTORS:
            if fields[selector].strip():
                if chosen is None:
                    chosen = selector
                    fields[selector] = "x"
                else:
                    fields[selector] = ""
    return fields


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


def bold_target_surface(sentence: str, target_surface: str) -> str:
    idx = sentence.find(target_surface)
    if idx < 0:
        return escape_html(sentence)
    before = sentence[:idx]
    match = sentence[idx : idx + len(target_surface)]
    after = sentence[idx + len(target_surface) :]
    return f"{escape_html(before)}<b>{escape_html(match)}</b>{escape_html(after)}"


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
    url = base_url.rstrip("/") + endpoint
    return http_post_json(url, body, timeout=timeout)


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
    text = json.dumps(data, ensure_ascii=False)
    match = SINGLE_GLOSSARY_RE.search(text)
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
    fields_list = response.get("fields") or []
    sanitized_fields = []
    for row in fields_list:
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
            tok = yomitan_post(
                yomitan_url,
                "/tokenize",
                {"text": term, "scanLength": 16},
                timeout=10.0,
            )
            result["tokens"] = tok
        except Exception as exc:
            result["tokenizeError"] = str(exc)
    return result


def render_yomitan_html(entries: list[dict], ui_lang: str = "auto") -> str:
    html_doc_lang = "zh-CN" if ui_lang == "zh" else ("en" if ui_lang == "auto" else ui_lang)
    check_icon = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="M2.5 6.3 5 8.8 9.6 3.4"/></svg>'
    rows: list[str] = []
    for entry in entries:
        lang = str(entry.get("language") or "japanese")
        html_lang = HTML_LANG_MAP.get(lang, lang)
        created_at = str(entry.get("createdAt") or "")
        entry_id = str(entry.get("id") or "")
        original = str(entry.get("originalDraft") or "")
        accepted = str(entry.get("acceptedText") or "")
        highlighted = str(entry.get("highlightedSentenceHTML") or escape_html(accepted))
        search_text = " ".join(
            str(x)
            for x in [
                accepted,
                original,
                entry.get("userIntent") or "",
                entry.get("intentDifference") or "",
                entry.get("draftReading") or "",
                entry.get("explanation") or "",
                entry.get("note") or "",
            ]
        ).lower()

        meta_lines: list[str] = []
        if original and original != accepted:
            meta_lines.append(f'<div class="meta-row meta-orig"><span class="meta-label" data-i18n="orig">Original</span><span class="meta-text">{escape_html(original)}</span></div>')
        if entry.get("userIntent"):
            meta_lines.append(f'<div class="meta-row"><span class="meta-label" data-i18n="intent">Intent</span><span class="meta-text">{escape_html(str(entry["userIntent"]))}</span></div>')
        if entry.get("intentDifference"):
            meta_lines.append(f'<div class="meta-row"><span class="meta-label" data-i18n="diff">Gap</span><span class="meta-text">{escape_html(str(entry["intentDifference"]))}</span></div>')
        elif entry.get("draftReading"):
            meta_lines.append(f'<div class="meta-row"><span class="meta-label" data-i18n="reading">Reading</span><span class="meta-text">{escape_html(str(entry["draftReading"]))}</span></div>')
        if entry.get("explanation"):
            meta_lines.append(f'<div class="meta-row"><span class="meta-label" data-i18n="note">Note</span><span class="meta-text">{escape_html(str(entry["explanation"]))}</span></div>')
        meta_block = f'<div class="meta">{"".join(meta_lines)}</div>' if meta_lines else ""
        escaped_id = escape_html(entry_id)
        copy_icon = '<svg viewBox="0 0 16 16" aria-hidden="true"><rect x="5.5" y="5.5" width="7.5" height="7.5" rx="1.6"/><path d="M10.5 5.5V4A1.5 1.5 0 0 0 9 2.5H4A1.5 1.5 0 0 0 2.5 4v5A1.5 1.5 0 0 0 4 10.5h1.5"/></svg>'
        status = str(entry.get("cardStatus") or "pending")
        done_class = " is-done" if status == "created" else ""
        pressed = "true" if status == "created" else "false"
        rows.append(
            f'<article class="card{done_class}" data-id="{escaped_id}" data-status="{escape_html(status)}" '
            f'data-search="{escape_html(search_text)}" '
            f'data-plain="{escape_html(accepted)}" data-html="{escape_html(highlighted)}">'
            f'<button type="button" class="done-btn" data-done-for="{escaped_id}" aria-pressed="{pressed}" aria-label="Mark as done">{check_icon}</button>'
            f'<div class="main"><p class="sentence" lang="{escape_html(html_lang)}">{highlighted}</p>{meta_block}</div>'
            f'<div class="aside"><time class="time" datetime="{escape_html(created_at)}">{escape_html(created_at)}</time>'
            f'<button type="button" class="icon-btn copy-btn" title="Copy (⌥-click for <b> HTML)" aria-label="Copy">{copy_icon}</button></div>'
            f"</article>"
        )
    body = "\n".join(rows) if rows else '<div class="empty" data-i18n="emptyAll">No accepted rewrite entries yet.</div>'
    return f"""<!doctype html>
<html lang="{escape_html(html_doc_lang)}" data-ui-lang="{escape_html(ui_lang)}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>NaturalKana — Rewrite History</title>
<style>
:root {{
  color-scheme: light dark;
  --bg: #f6f7f9;
  --sheet: #ffffff;
  --sheet-border: rgba(15, 23, 42, 0.08);
  --sheet-shadow: 0 1px 2px rgba(15, 23, 42, 0.04), 0 8px 24px rgba(15, 23, 42, 0.04);
  --hairline: rgba(15, 23, 42, 0.07);
  --ink: #111827;
  --ink-2: #4b5563;
  --ink-3: #6b7280;
  --ink-4: #9ca3af;
  --hover: #f7f8fa;
  --control: rgba(15, 23, 42, 0.045);
  --control-hover: rgba(15, 23, 42, 0.075);
  --accent: #0a66ff;
  --accent-soft: rgba(10, 102, 255, 0.09);
  --done: #16a34a;
  --done-border: rgba(15, 23, 42, 0.2);
  --copy-bg: #ffffff;
  --copy-border: rgba(15, 23, 42, 0.12);
  --font: "Hiragino Sans", "Hiragino Kaku Gothic ProN", "PingFang SC", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
}}
@media (prefers-color-scheme: dark) {{
  :root {{
    --bg: #121316;
    --sheet: #1a1c20;
    --sheet-border: rgba(255, 255, 255, 0.08);
    --sheet-shadow: 0 1px 2px rgba(0, 0, 0, 0.24), 0 12px 32px rgba(0, 0, 0, 0.28);
    --hairline: rgba(255, 255, 255, 0.07);
    --ink: #f3f4f6;
    --ink-2: #b6bcc6;
    --ink-3: #8b93a1;
    --ink-4: #68707d;
    --hover: #212429;
    --control: rgba(255, 255, 255, 0.06);
    --control-hover: rgba(255, 255, 255, 0.1);
    --accent: #58a6ff;
    --accent-soft: rgba(88, 166, 255, 0.14);
    --done: #3fb950;
    --done-border: rgba(255, 255, 255, 0.24);
    --copy-bg: #262930;
    --copy-border: rgba(255, 255, 255, 0.14);
  }}
}}
* {{ box-sizing: border-box; }}
body {{
  margin: 0;
  padding: 36px 20px 64px;
  background: var(--bg);
  color: var(--ink);
  font-family: var(--font);
  -webkit-font-smoothing: antialiased;
  line-height: 1.5;
}}
.wrap {{ max-width: 780px; margin: 0 auto; }}
.brand {{
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 18px;
  padding: 0 4px;
}}
.brand-mark {{
  width: 34px;
  height: 34px;
  border-radius: 10px;
  background: linear-gradient(145deg, #6366f1, #4f46e5);
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  box-shadow: 0 3px 10px rgba(79, 70, 229, 0.24);
}}
.brand-mark svg {{ width: 20px; height: 20px; }}
.brand-copy {{ min-width: 0; }}
.brand h1 {{
  margin: 0;
  font-size: 17px;
  font-weight: 600;
  letter-spacing: -0.015em;
  line-height: 1.25;
}}
.brand .lead {{
  margin: 2px 0 0;
  font-size: 12.5px;
  color: var(--ink-3);
}}
.brand kbd {{
  display: inline-block;
  padding: 0 5px;
  font-family: inherit;
  font-size: 11px;
  font-weight: 500;
  color: var(--ink-2);
  background: var(--sheet);
  border: 1px solid var(--sheet-border);
  border-radius: 5px;
  line-height: 1.45;
  vertical-align: 1px;
}}
.sheet {{
  background: var(--sheet);
  border: 1px solid var(--sheet-border);
  border-radius: 14px;
  box-shadow: var(--sheet-shadow);
  overflow: hidden;
}}
.toolbar {{
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  height: 46px;
  padding: 0 18px 0 22px;
  border-bottom: 1px solid var(--hairline);
}}
.tabs {{
  display: flex;
  align-items: stretch;
  gap: 20px;
  height: 100%;
  flex-shrink: 0;
}}
.tab {{
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  border: 0;
  background: transparent;
  color: var(--ink-3);
  font-family: inherit;
  font-size: 13px;
  font-weight: 450;
  padding: 0;
  cursor: pointer;
  white-space: nowrap;
  transition: color 0.14s ease;
}}
.tab:hover {{ color: var(--ink); }}
.tab.active {{ color: var(--ink); font-weight: 600; }}
.tab.active::after {{
  content: "";
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 2px;
  border-radius: 2px;
  background: var(--accent);
}}
.tab-count {{
  font-size: 11px;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  color: var(--ink-4);
}}
.tab.active .tab-count {{ color: var(--accent); }}
.tools {{
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}}
.toggle-btn {{
  border: 0;
  background: var(--control);
  color: var(--ink-2);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  height: 26px;
  padding: 0 10px;
  border-radius: 7px;
  cursor: pointer;
  white-space: nowrap;
  transition: background 0.14s ease, color 0.14s ease;
}}
.toggle-btn:hover {{ background: var(--control-hover); color: var(--ink); }}
.toggle-btn[aria-pressed="true"] {{
  background: var(--accent-soft);
  color: var(--accent);
}}
.search {{
  position: relative;
  display: flex;
  align-items: center;
  width: 170px;
  max-width: 34vw;
}}
.search svg {{
  position: absolute;
  left: 9px;
  width: 13px;
  height: 13px;
  color: var(--ink-4);
  pointer-events: none;
}}
.search input {{
  width: 100%;
  height: 26px;
  border: 0;
  outline: none;
  border-radius: 7px;
  background: var(--control);
  color: var(--ink);
  font-family: inherit;
  font-size: 12.5px;
  padding: 0 10px 0 28px;
  transition: background 0.14s ease, box-shadow 0.14s ease;
}}
.search input::placeholder {{ color: var(--ink-4); }}
.search input:focus {{
  background: var(--sheet);
  box-shadow: 0 0 0 1.5px var(--accent);
}}
.list {{ display: flex; flex-direction: column; }}
.card {{
  position: relative;
  display: flex;
  align-items: flex-start;
  gap: 13px;
  padding: 18px 22px 17px 21px;
  transition: background 0.14s ease, opacity 0.18s ease;
}}
.card + .card::before {{
  content: "";
  position: absolute;
  top: 0;
  left: 54px;
  right: 22px;
  height: 1px;
  background: var(--hairline);
}}
.card:hover {{ background: var(--hover); }}
.card[hidden] {{ display: none; }}
.done-btn {{
  width: 20px;
  height: 20px;
  margin-top: 7px;
  padding: 0;
  flex-shrink: 0;
  border-radius: 50%;
  border: 1.5px solid var(--done-border);
  background: transparent;
  color: transparent;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  transition: border-color 0.14s ease, background 0.14s ease, color 0.14s ease;
}}
.done-btn svg {{
  width: 11px;
  height: 11px;
  fill: none;
  stroke: currentColor;
  stroke-width: 2;
  stroke-linecap: round;
  stroke-linejoin: round;
}}
.card:hover .done-btn {{ border-color: var(--ink-3); }}
.card.is-done {{ opacity: 0.46; }}
.card.is-done .done-btn {{
  border-color: var(--done);
  background: var(--done);
  color: #ffffff;
}}
.main {{ flex: 1; min-width: 0; }}
.sentence {{
  margin: 0;
  padding-right: 0;
  font-size: 19.5px;
  font-weight: 450;
  line-height: 1.68;
  letter-spacing: -0.005em;
  color: var(--ink);
  word-break: break-word;
}}
.sentence b {{
  color: var(--accent);
  font-weight: 600;
  background: var(--accent-soft);
  padding: 0.5px 2.5px;
  border-radius: 4px;
  -webkit-box-decoration-break: clone;
  box-decoration-break: clone;
}}
.meta {{
  margin-top: 7px;
  display: grid;
  gap: 4px;
}}
body.clean-mode .meta {{ display: none; }}
.meta-row {{
  display: flex;
  align-items: baseline;
  gap: 8px;
  font-size: 12.5px;
  line-height: 1.55;
  color: var(--ink-3);
}}
.meta-orig {{ font-size: 13.5px; color: var(--ink-2); }}
.meta-label {{
  flex-shrink: 0;
  font-size: 11px;
  font-weight: 500;
  color: var(--ink-4);
  min-width: 30px;
}}
html[data-ui-lang="en"] .meta-label {{ min-width: 48px; }}
.meta-text {{ min-width: 0; word-break: break-word; }}
.aside {{
  position: relative;
  flex-shrink: 0;
  min-width: 56px;
  height: 28px;
  margin-top: 2px;
  display: flex;
  align-items: center;
  justify-content: flex-end;
}}
.time {{
  font-size: 11.5px;
  color: var(--ink-4);
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  transition: opacity 0.12s ease;
}}
.icon-btn {{
  position: absolute;
  right: 0;
  top: 0;
  width: 28px;
  height: 28px;
  padding: 0;
  border: 0;
  border-radius: 7px;
  background: transparent;
  color: var(--ink-3);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  opacity: 0;
  pointer-events: none;
  transition: opacity 0.12s ease, background 0.12s ease, color 0.12s ease;
}}
.icon-btn svg {{
  width: 15px;
  height: 15px;
  fill: none;
  stroke: currentColor;
  stroke-width: 1.65;
  stroke-linecap: round;
  stroke-linejoin: round;
}}
.icon-btn:hover {{ background: var(--control-hover); color: var(--ink); }}
.copy-btn.copied {{ color: var(--done); }}
.card:hover .time,
.card:focus-within .time {{ opacity: 0; }}
.card:hover .copy-btn,
.card:focus-within .copy-btn {{ opacity: 1; pointer-events: auto; }}
.empty {{
  padding: 56px 24px;
  text-align: center;
  font-size: 13.5px;
  color: var(--ink-3);
}}
.empty[hidden] {{ display: none; }}
@media (max-width: 660px) {{
  body {{ padding: 18px 12px 48px; }}
  .toolbar {{ height: auto; flex-wrap: wrap; padding: 10px 14px; gap: 10px; }}
  .tabs {{ height: 30px; gap: 16px; }}
  .tab.active::after {{ bottom: -10px; }}
  .tools {{ width: 100%; }}
  .search {{ flex: 1; max-width: none; }}
  .card {{ flex-wrap: wrap; gap: 10px 12px; }}
  .sentence {{ font-size: 18px; }}
  .aside {{ width: 100%; min-width: 0; padding-left: 32px; justify-content: space-between; margin-top: 0; }}
  .copy-btn {{ position: static; opacity: 1; pointer-events: auto; }}
  .card:hover .time {{ opacity: 1; }}
}}
</style>
</head>
<body>
<div class="wrap">
  <header class="brand">
    <div class="brand-mark" aria-hidden="true">
      <svg viewBox="0 0 24 24" fill="none">
        <path d="M5 7.5A2.5 2.5 0 0 1 7.5 5h9A2.5 2.5 0 0 1 19 7.5v6a2.5 2.5 0 0 1-2.5 2.5H11l-4 3v-3H7.5A2.5 2.5 0 0 1 5 13.5v-6Z" fill="#fff"/>
        <rect x="8.5" y="8.8" width="7" height="1.8" rx="0.9" fill="#4f46e5"/>
        <rect x="8.5" y="12.1" width="4.5" height="1.8" rx="0.9" fill="#4f46e5"/>
      </svg>
    </div>
    <div class="brand-copy">
      <h1 data-i18n="title">NaturalKana</h1>
      <p class="lead" data-i18n-html="lead">Hold <kbd>Shift</kbd> and hover over any expression to scan with Yomitan.</p>
    </div>
  </header>
  <main class="sheet">
    <div class="toolbar">
      <nav class="tabs" role="tablist" aria-label="Filter">
        <button type="button" class="tab active" role="tab" data-filter="all" aria-selected="true"><span data-i18n="tabAll">All</span><span class="tab-count" data-count="all"></span></button>
        <button type="button" class="tab" role="tab" data-filter="todo" aria-selected="false"><span data-i18n="tabTodo">To Mine</span><span class="tab-count" data-count="todo"></span></button>
        <button type="button" class="tab" role="tab" data-filter="done" aria-selected="false"><span data-i18n="tabDone">Done</span><span class="tab-count" data-count="done"></span></button>
      </nav>
      <div class="tools">
        <button type="button" class="toggle-btn" id="clean-toggle" aria-pressed="false" data-i18n="cleanView">Clean View</button>
        <label class="search">
          <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><circle cx="7" cy="7" r="4.5"/><path d="m10.5 10.5 3 3"/></svg>
          <input id="search-input" type="search" placeholder="Search" autocomplete="off">
        </label>
      </div>
    </div>
    <div class="list" id="card-list">
      {body}
      <div class="empty" id="filter-empty" hidden data-i18n="emptyFiltered">No matching sentences.</div>
    </div>
  </main>
</div>
<script>
(() => {{
  const DONE_KEY = "nk_yomitan_done";
  const CLEAN_KEY = "nk_yomitan_clean";
  const I18N = {{
    zh: {{
      title: "润色历史",
      lead: '使用 Yomitan 时按住 <kbd>Shift</kbd> 悬停任意表达即可查词，每条句子已与说明隔离。',
      tabAll: "全部",
      tabTodo: "待采词",
      tabDone: "已完成",
      cleanView: "仅看例句",
      search: "搜索",
      orig: "原句",
      intent: "原意",
      diff: "辨析",
      reading: "理解",
      note: "说明",
      copy: "复制",
      copied: "已复制",
      copyTitle: "复制采纳句（按住 ⌥ 复制 <b> 高亮 HTML）",
      emptyAll: "暂无已采纳的改写记录。",
      emptyFiltered: "没有符合条件的句子。"
    }},
    en: {{
      title: "Rewrite History",
      lead: 'Using Yomitan? Hold <kbd>Shift</kbd> and hover over any expression. Each sentence stays isolated for clean mining.',
      tabAll: "All",
      tabTodo: "To Mine",
      tabDone: "Done",
      cleanView: "Clean View",
      search: "Search",
      orig: "Original",
      intent: "Intent",
      diff: "Gap",
      reading: "Reading",
      note: "Note",
      copy: "Copy",
      copied: "Copied",
      copyTitle: "Copy sentence (⌥-click for <b> HTML)",
      emptyAll: "No accepted rewrite entries yet.",
      emptyFiltered: "No matching sentences."
    }},
    ja: {{
      title: "推敲履歴",
      lead: 'Yomitan 利用時は <kbd>Shift</kbd> を押しながら語句にカーソルを合わせます。例文のみが独立しています。',
      tabAll: "すべて",
      tabTodo: "未完了",
      tabDone: "完了",
      cleanView: "例文のみ",
      search: "検索",
      orig: "原文",
      intent: "意図",
      diff: "ずれ",
      reading: "解釈",
      note: "説明",
      copy: "コピー",
      copied: "完了",
      copyTitle: "文をコピー（⌥クリックで <b> HTML）",
      emptyAll: "採用された言い換えはまだありません。",
      emptyFiltered: "一致する文がありません。"
    }}
  }};

  const rawLang = document.documentElement.dataset.uiLang || "auto";
  const nav = (navigator.language || "en").toLowerCase();
  const lang = I18N[rawLang] ? rawLang : (nav.startsWith("zh") ? "zh" : nav.startsWith("ja") ? "ja" : "en");
  document.documentElement.dataset.uiLang = lang;
  const t = I18N[lang];
  document.title = `NaturalKana — ${{t.title}}`;
  document.querySelectorAll("[data-i18n]").forEach((el) => {{
    const key = el.getAttribute("data-i18n");
    if (t[key]) el.textContent = t[key];
  }});
  document.querySelectorAll("[data-i18n-html]").forEach((el) => {{
    const key = el.getAttribute("data-i18n-html");
    if (t[key]) el.innerHTML = t[key];
  }});
  const searchInput = document.getElementById("search-input");
  if (searchInput) searchInput.placeholder = t.search;
  document.querySelectorAll(".copy-btn").forEach((btn) => {{ btn.title = t.copyTitle; }});

  const fmtToday = new Intl.DateTimeFormat(undefined, {{ hour: "2-digit", minute: "2-digit", hour12: false }});
  const fmtOther = new Intl.DateTimeFormat(undefined, {{ month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hour12: false }});
  const now = new Date();
  document.querySelectorAll("time.time[datetime]").forEach((el) => {{
    const d = new Date(el.getAttribute("datetime") || "");
    if (Number.isNaN(d.getTime())) return;
    const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth() && d.getDate() === now.getDate();
    el.textContent = sameDay ? fmtToday.format(d) : fmtOther.format(d);
    el.title = d.toLocaleString();
  }});

  let done = {{}};
  try {{ done = JSON.parse(localStorage.getItem(DONE_KEY) || "{{}}") || {{}}; }} catch (_) {{}}
  document.querySelectorAll(".card[data-id]").forEach((card) => {{
    const id = card.getAttribute("data-id") || "";
    if (card.getAttribute("data-status") === "created" && done[id] === undefined) done[id] = true;
  }});
  let filter = "all";
  const cards = Array.from(document.querySelectorAll(".card[data-id]"));
  const filterEmpty = document.getElementById("filter-empty");

  const render = () => {{
    const q = (searchInput ? searchInput.value : "").trim().toLowerCase();
    let allCount = 0;
    let todoCount = 0;
    let doneCount = 0;
    let visible = 0;
    cards.forEach((card) => {{
      const id = card.getAttribute("data-id") || "";
      const isDone = Boolean(done[id]);
      card.classList.toggle("is-done", isDone);
      const btn = card.querySelector(".done-btn");
      if (btn) btn.setAttribute("aria-pressed", isDone ? "true" : "false");
      const matchesSearch = !q || (card.getAttribute("data-search") || "").includes(q);
      if (matchesSearch) {{
        allCount += 1;
        if (isDone) doneCount += 1; else todoCount += 1;
      }}
      const matchesFilter = filter === "all" || (filter === "done" ? isDone : !isDone);
      const show = matchesSearch && matchesFilter;
      card.hidden = !show;
      if (show) visible += 1;
    }});
    const counts = {{ all: allCount, todo: todoCount, done: doneCount }};
    document.querySelectorAll("[data-count]").forEach((el) => {{
      const k = el.getAttribute("data-count");
      const n = counts[k] || 0;
      el.textContent = n > 0 ? String(n) : "";
    }});
    if (filterEmpty) filterEmpty.hidden = cards.length === 0 || visible > 0;
  }};

  document.querySelectorAll(".tab[data-filter]").forEach((tab) => {{
    tab.addEventListener("click", () => {{
      filter = tab.getAttribute("data-filter") || "all";
      document.querySelectorAll(".tab[data-filter]").forEach((other) => {{
        const active = other === tab;
        other.classList.toggle("active", active);
        other.setAttribute("aria-selected", active ? "true" : "false");
      }});
      render();
    }});
  }});

  document.querySelectorAll(".done-btn[data-done-for]").forEach((btn) => {{
    btn.addEventListener("click", () => {{
      const id = btn.getAttribute("data-done-for");
      if (!id) return;
      if (done[id]) delete done[id]; else done[id] = true;
      try {{ localStorage.setItem(DONE_KEY, JSON.stringify(done)); }} catch (_) {{}}
      render();
    }});
  }});

  const copyText = async (value) => {{
    if (navigator.clipboard && navigator.clipboard.writeText) {{
      await navigator.clipboard.writeText(value);
      return;
    }}
    const area = document.createElement("textarea");
    area.value = value;
    document.body.appendChild(area);
    area.select();
    document.execCommand("copy");
    area.remove();
  }};

  const COPY_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><rect x="5.5" y="5.5" width="7.5" height="7.5" rx="1.6"/><path d="M10.5 5.5V4A1.5 1.5 0 0 0 9 2.5H4A1.5 1.5 0 0 0 2.5 4v5A1.5 1.5 0 0 0 4 10.5h1.5"/></svg>';
  const CHECK_BTN_ICON = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M3.2 8.4 6.4 11.6 12.8 4.8"/></svg>';
  document.querySelectorAll(".copy-btn").forEach((btn) => {{
    let timer;
    btn.addEventListener("click", async (ev) => {{
      const card = btn.closest(".card");
      if (!card) return;
      const value = ev.altKey ? (card.getAttribute("data-html") || "") : (card.getAttribute("data-plain") || "");
      try {{
        await copyText(value);
        btn.innerHTML = CHECK_BTN_ICON;
        btn.classList.add("copied");
        btn.title = t.copied;
        clearTimeout(timer);
        timer = setTimeout(() => {{
          btn.innerHTML = COPY_ICON;
          btn.classList.remove("copied");
          btn.title = t.copyTitle;
        }}, 1400);
      }} catch (_) {{}}
    }});
  }});

  const cleanBtn = document.getElementById("clean-toggle");
  let clean = false;
  try {{ clean = localStorage.getItem(CLEAN_KEY) === "1"; }} catch (_) {{}}
  const syncClean = () => {{
    document.body.classList.toggle("clean-mode", clean);
    if (cleanBtn) cleanBtn.setAttribute("aria-pressed", clean ? "true" : "false");
  }};
  if (cleanBtn) {{
    cleanBtn.addEventListener("click", () => {{
      clean = !clean;
      try {{ localStorage.setItem(CLEAN_KEY, clean ? "1" : "0"); }} catch (_) {{}}
      syncClean();
    }});
  }}
  syncClean();

  if (searchInput) {{
    searchInput.addEventListener("input", render);
  }}

  window.addEventListener("keydown", (ev) => {{
    if ((ev.metaKey || ev.ctrlKey) && ev.key.toLowerCase() === "f" && searchInput) {{
      ev.preventDefault();
      searchInput.focus();
      searchInput.select();
    }} else if (ev.key === "/" && document.activeElement !== searchInput && searchInput) {{
      ev.preventDefault();
      searchInput.focus();
    }} else if (ev.key === "Escape" && searchInput && (document.activeElement === searchInput || searchInput.value)) {{
      searchInput.value = "";
      searchInput.blur();
      render();
    }}
  }});

  render();
}})();
</script>
</body>
</html>
"""


def print_json(data: object) -> None:
    print(json.dumps(data, ensure_ascii=False, indent=2))


def cmd_schema(_args: argparse.Namespace) -> int:
    print_json(
        {
            "cardStrategies": {
                "grammar_or_phrasing_card": {
                    "command": "add-note",
                    "bestFor": "Grammar, particle, preposition, article, tense/aspect, collocation, or phrasing-gap mistakes in any language.",
                    "recommendedModels": ["Basic", "Cloze", "custom grammar note types from anki-info"],
                    "guidance": "Inspect `anki-info` first and match the user's actual templates. Use active recall on Front (context/prompt/cloze), put highlighted rewrite + concise mistake-rule summary on Back, and store a short summary via --note.",
                },
                "vocabulary_or_idiom_card": {
                    "command": "add-note",
                    "bestFor": "Vocabulary, phrases, or idioms worth remembering in any language (English, Japanese, Chinese, Korean, French, Russian).",
                    "recommendedModels": ["any existing vocabulary, Basic, or Cloze template from anki-info"],
                    "guidance": "Match the user's installed template fields via `anki-info`; include the target expression, meaning, <b>...</b>-highlighted example sentence, and mistake contrast.",
                },
                "optional_japanese_lapis_card": {
                    "command": "add-lapis",
                    "optional": True,
                    "bestFor": "Optional helper strictly for Japanese vocabulary/idioms when `anki-info` includes the `Lapis` note type.",
                    "recommendedModels": ["Lapis"],
                    "guidance": "Only use when the entry is Japanese and `Lapis` exists in `anki-info`. Yomitan API (127.0.0.1:19633) is completely optional — skip it if unreachable and fill fields directly.",
                },
            },
            "noteType": "Lapis",
            "reference": "https://github.com/donkuri/lapis",
            "orderedFields": LAPIS_FIELDS,
            "cardSelectors": LAPIS_CARD_SELECTORS,
            "rules": {
                "ExpressionFurigana": "Use plain bracket format (e.g. 漢字[かんじ]); never <ruby> HTML tags.",
                "Sentence": "Highlight target or changed expression with <b>...</b>.",
                "SentenceFurigana": "Leave empty by default (AJT Japanese / Lapis recommendation preserves <b> bold formatting).",
                "cardSelectors": "Set at most one of IsWordAndSentenceCard, IsClickCard, IsSentenceCard, IsAudioCard to 'x'.",
                "MiscInfo": "Include original draft, intent/reading contrast, and explanation separated by <br>.",
            },
            "yomitanAPI": {
                "optional": True,
                "defaultURL": DEFAULT_YOMITAN_URL,
                "markers": BASE_YOMITAN_MARKERS,
                "endpoints": ["/yomitanVersion", "/ankiCardFormats", "/ankiFields", "/tokenize"],
                "fallbackWhenUnreachable": "Yomitan API is optional. If yomitan_api_unreachable is returned, skip it and fill fields directly without asking the user to install or configure Yomitan.",
            },
            "recommendedWorkflow": [
                "list --ids <id1,id2> (or list --status pending)",
                "anki-info (inspect all installed decks, note types, and field names without assuming a fixed template)",
                "Summarize each mistake and match the right existing template per item and language",
                "add-note --id <id> --deck <Deck> --model <Model> --fields-json '{...}' --note '<summary>' (primary command for any language & template)",
                "add-lapis --id <id> --deck <Deck> [--use-yomitan] (optional helper only for Japanese lexical entries when Lapis is installed; degrades gracefully if Yomitan API is absent)",
                "export-tsv --output out.tsv --model <Model> --fields-order '<f1,f2,...>' --notes-json '[...]' (offline fallback)",
            ],
        }
    )
    return 0


def normalize_status(value: str) -> str:
    return "skipped" if value == "ignored" else value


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
                "hint": "Yomitan API is optional. Skip yomitan-lookup and fill Anki fields directly via add-note or add-lapis without asking the user to configure Yomitan.",
            }
        )
        return 1
    except Exception as exc:
        print_json({"ok": False, "error": "yomitan_lookup_failed", "detail": str(exc)})
        return 1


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
        target_models = [args.model] if (args.model and args.model in models) else [m for m in models if "lapis" in m.lower()]
        matching_lapis = {m: all_model_fields[m] for m in target_models if m in all_model_fields}
        print_json(
            {
                "ok": True,
                "url": args.anki_url,
                "version": version,
                "decks": decks,
                "models": models,
                "modelFields": all_model_fields,
                "matchingLapisModels": matching_lapis,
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


def find_entry_or_error(doc: dict, entry_id: str) -> tuple[int, dict]:
    for idx, entry in enumerate(doc.get("entries", [])):
        if entry.get("id") == entry_id:
            return idx, entry
    raise KeyError(f"History entry not found: {entry_id}")


def apply_yomitan_to_lapis(fields: dict[str, str], lookup: dict) -> list[dict]:
    """Fill blank Lapis fields from the first Yomitan `/ankiFields` entry and return media payloads."""
    entries = lookup.get("fields") or []
    if not entries:
        return []
    first = entries[0]
    main_marker = lookup.get("mainDefinitionMarker") or "glossary-first"
    mapping = {
        "Expression": "expression",
        "ExpressionFurigana": "furigana-plain",
        "ExpressionReading": "reading",
        "ExpressionAudio": "audio",
        "MainDefinition": main_marker,
        "Glossary": "glossary",
        "PitchPosition": "pitch-accent-positions",
        "PitchCategories": "pitch-accent-categories",
        "Frequency": "frequencies",
        "FreqSort": "frequency-harmonic-rank",
    }
    for lapis_name, marker in mapping.items():
        if not fields.get(lapis_name) and first.get(marker):
            fields[lapis_name] = str(first[marker])
    if not fields.get("MainDefinition") and first.get("glossary-first"):
        fields["MainDefinition"] = str(first["glossary-first"])
    media: list[dict] = []
    for item in (lookup.get("audioMedia") or []) + (lookup.get("dictionaryMedia") or []):
        filename = item.get("ankiFilename")
        content = item.get("content")
        if filename and content:
            media.append({"filename": filename, "data": content})
    return media


def cmd_add_lapis(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    with file_lock(history_path, exclusive=False):
        doc = load_document(history_path)
        try:
            _, entry = find_entry_or_error(doc, args.id)
        except KeyError as exc:
            print_json({"ok": False, "error": "entry_not_found", "detail": str(exc)})
            return 1

    base_fields = {name: "" for name in LAPIS_FIELDS}
    if args.expression:
        base_fields["Expression"] = args.expression
    accepted = str(entry.get("acceptedText") or "")
    if args.target_surface:
        base_fields["Sentence"] = bold_target_surface(accepted, args.target_surface)
    else:
        base_fields["Sentence"] = str(entry.get("highlightedSentenceHTML") or escape_html(accepted))
    base_fields["MiscInfo"] = suggested_misc_info_html(entry)

    media_to_upload: list[dict] = []
    yomitan_used = False
    yomitan_skipped: str | None = None
    if args.use_yomitan:
        lookup_term = args.expression or args.target_surface or (entry.get("changedSpans") or [""])[0] or accepted
        try:
            lookup = perform_yomitan_lookup(
                term=lookup_term,
                yomitan_url=args.yomitan_url,
                max_entries=1,
                include_media=not args.dry_run,
            )
            media_to_upload = apply_yomitan_to_lapis(base_fields, lookup)
            yomitan_used = True
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            if args.require_yomitan:
                print_json({"ok": False, "error": "yomitan_api_unreachable", "optional": True, "detail": str(exc)})
                return 1
            yomitan_skipped = "yomitan_api_unreachable"

    if args.fields_json:
        try:
            overrides = json.loads(args.fields_json)
            if not isinstance(overrides, dict):
                raise ValueError("--fields-json must be a JSON object")
        except Exception as exc:
            print_json({"ok": False, "error": "invalid_fields_json", "detail": str(exc)})
            return 1
        for key, value in overrides.items():
            if key in base_fields and value is not None:
                base_fields[key] = str(value)

    if not base_fields["Expression"]:
        base_fields["Expression"] = args.expression or args.target_surface or (entry.get("changedSpans") or [""])[0]

    normalized = normalize_lapis_fields(base_fields, card_type=args.card_type)
    tags = [t.strip() for t in (args.tags or "").split(",") if t.strip()]

    note_payload = {
        "deckName": args.deck,
        "modelName": args.model,
        "fields": normalized,
        "tags": tags,
        "options": {"allowDuplicate": bool(args.allow_duplicate)},
    }

    if args.dry_run:
        payload = {
            "ok": True,
            "dryRun": True,
            "entryId": args.id,
            "note": note_payload,
            "mediaCount": len(media_to_upload),
            "yomitanUsed": yomitan_used,
        }
        if yomitan_skipped is not None:
            payload["yomitanSkipped"] = yomitan_skipped
        print_json(payload)
        return 0

    try:
        anki_invoke(args.anki_url, "createDeck", {"deck": args.deck})
        model_fields = anki_invoke(args.anki_url, "modelFieldNames", {"modelName": args.model})
        if isinstance(model_fields, list) and model_fields:
            note_payload["fields"] = {k: v for k, v in normalized.items() if k in model_fields}
        for media in media_to_upload:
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
        current["lapisFields"] = normalized
        doc["entries"][idx] = current
        save_document(history_path, doc)

    result_payload = {
        "ok": True,
        "entryId": args.id,
        "ankiNoteID": int(note_id),
        "model": args.model,
        "deck": args.deck,
        "fields": note_payload["fields"],
        "yomitanUsed": yomitan_used,
    }
    if yomitan_skipped is not None:
        result_payload["yomitanSkipped"] = yomitan_skipped
    print_json(result_payload)
    return 0


def cmd_add_note(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    try:
        raw_fields = json.loads(args.fields_json)
        if not isinstance(raw_fields, dict) or not raw_fields:
            raise ValueError("--fields-json must be a non-empty JSON object")
    except Exception as exc:
        print_json({"ok": False, "error": "invalid_fields_json", "detail": str(exc)})
        return 1

    with file_lock(history_path, exclusive=False):
        doc = load_document(history_path)
        try:
            _, _ = find_entry_or_error(doc, args.id)
        except KeyError as exc:
            print_json({"ok": False, "error": "entry_not_found", "detail": str(exc)})
            return 1

    fields = {str(k): ("" if v is None else str(v)) for k, v in raw_fields.items()}
    if "ExpressionFurigana" in fields:
        fields["ExpressionFurigana"] = sanitize_plain_furigana(fields["ExpressionFurigana"])
    if all(sel in fields for sel in LAPIS_CARD_SELECTORS):
        chosen: str | None = None
        for sel in LAPIS_CARD_SELECTORS:
            if fields[sel].strip():
                if chosen is None:
                    chosen = sel
                    fields[sel] = "x"
                else:
                    fields[sel] = ""

    tags = [t.strip() for t in (args.tags or "").split(",") if t.strip()]
    note_payload = {
        "deckName": args.deck,
        "modelName": args.model,
        "fields": fields,
        "tags": tags,
        "options": {"allowDuplicate": bool(args.allow_duplicate)},
    }

    if args.dry_run:
        print_json({"ok": True, "dryRun": True, "entryId": args.id, "note": note_payload})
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
        if all(name in note_payload["fields"] for name in LAPIS_FIELDS):
            current["lapisFields"] = normalize_lapis_fields(note_payload["fields"])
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
    custom_order = [f.strip() for f in (args.fields_order or "").split(",") if f.strip()]
    field_order = custom_order if custom_order else LAPIS_FIELDS
    is_lapis_schema = not custom_order
    rows_to_write: list[tuple[str | None, dict[str, str], str]] = []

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
            if is_lapis_schema:
                fields = normalize_lapis_fields({k: str(v) for k, v in raw_fields.items() if k in LAPIS_FIELDS})
            else:
                fields = {name: ("" if raw_fields.get(name) is None else str(raw_fields.get(name))) for name in field_order}
            tags = item.get("tags") or args.tags
            if isinstance(tags, list):
                tags_str = " ".join(str(t).strip() for t in tags if str(t).strip())
            else:
                tags_str = " ".join(t.strip() for t in str(tags).split(",") if t.strip())
            rows_to_write.append((item.get("id"), fields, tags_str))
    else:
        with file_lock(history_path, exclusive=False):
            doc = load_document(history_path)
        entries = doc.get("entries", [])
        status = normalize_status(args.status)
        if status != "all":
            entries = [e for e in entries if (e.get("cardStatus") or "pending") == status]
        tags_str = " ".join(t.strip() for t in (args.tags or "").split(",") if t.strip())
        for entry in entries:
            raw = dict(entry.get("lapisFields") or {})
            if not raw.get("Expression") and entry.get("changedSpans"):
                raw["Expression"] = str(entry["changedSpans"][0])
            if not raw.get("Sentence"):
                raw["Sentence"] = str(entry.get("highlightedSentenceHTML") or escape_html(str(entry.get("acceptedText") or "")))
            if not raw.get("MiscInfo"):
                raw["MiscInfo"] = suggested_misc_info_html(entry)
            rows_to_write.append((entry.get("id"), normalize_lapis_fields(raw), tags_str))

    header_lines = [
        "#separator:tab",
        "#html:true",
        f"#notetype:{args.model}",
    ]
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
    content = "\n".join(header_lines + body_lines) + "\n"
    output_path.write_text(content, encoding="utf-8")

    if args.mark_created:
        exported_ids = {eid for eid, _, _ in rows_to_write if eid}
        if exported_ids:
            with file_lock(history_path, exclusive=True):
                doc = load_document(history_path)
                now = iso_now()
                fields_by_id = {eid: f for eid, f, _ in rows_to_write if eid}
                for entry in doc.get("entries", []):
                    eid = entry.get("id")
                    if eid in exported_ids:
                        entry["cardStatus"] = "created"
                        entry["ankiModel"] = args.model
                        if args.deck:
                            entry["ankiDeck"] = args.deck
                        entry["exportedAt"] = now
                        if is_lapis_schema:
                            entry["lapisFields"] = fields_by_id[eid]
                save_document(history_path, doc)

    print_json({"ok": True, "output": str(output_path), "count": len(rows_to_write)})
    return 0


def cmd_yomitan_page(args: argparse.Namespace) -> int:
    history_path = Path(args.file).expanduser()
    with file_lock(history_path, exclusive=False):
        doc = load_document(history_path)
    entries = doc.get("entries", [])
    status = normalize_status(args.status)
    if status != "all":
        entries = [e for e in entries if (e.get("cardStatus") or "pending") == status]
    output_path = Path(args.output).expanduser() if args.output else (history_path.parent / "yomitan-review.html")
    content = render_yomitan_html(entries).encode("utf-8")
    write_atomic(output_path, content, prefix=".yomitan-review")
    if args.open:
        if sys.platform == "darwin":
            subprocess.run(["open", str(output_path)], check=False)
        else:
            webbrowser.open(output_path.resolve().as_uri())
    print_json({"ok": True, "output": str(output_path), "count": len(entries)})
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


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="NaturalKana Helper history and Anki CLI (with optional Lapis & Yomitan helpers)")
    parser.add_argument("--file", default=str(default_history_path()), help="Path to history.json")
    sub = parser.add_subparsers(dest="command", required=True)

    p_schema = sub.add_parser("schema", help="Print card-creation strategies, optional Lapis schema, and recommended Agent workflow")
    p_schema.set_defaults(func=cmd_schema)

    p_list = sub.add_parser("list", help="List history entries as JSON")
    p_list.add_argument("--status", choices=["pending", "created", "skipped", "ignored", "all"], default=None)
    p_list.add_argument("--ids", default=None, help="Comma-separated entry IDs to return in order")
    p_list.add_argument("--lang", default=None)
    p_list.add_argument("--limit", type=int, default=0)
    p_list.set_defaults(func=cmd_list)

    p_lookup = sub.add_parser("yomitan-lookup", help="Optional: query local Yomitan API (/ankiFields, optional /tokenize)")
    p_lookup.add_argument("term")
    p_lookup.add_argument("--yomitan-url", default=DEFAULT_YOMITAN_URL)
    p_lookup.add_argument("--max-entries", type=int, default=3)
    p_lookup.add_argument("--include-media", action="store_true")
    p_lookup.add_argument("--tokenize", action="store_true")
    p_lookup.set_defaults(func=cmd_yomitan_lookup)

    p_info = sub.add_parser("anki-info", help="Query AnkiConnect decks, note types, and fields")
    p_info.add_argument("--anki-url", default=DEFAULT_ANKI_URL)
    p_info.add_argument("--model", default=None, help="Optional model name to highlight in matchingLapisModels")
    p_info.set_defaults(func=cmd_anki_info)

    p_add_note = sub.add_parser("add-note", help="Create an Anki note using any note type and mark history created")
    p_add_note.add_argument("--id", required=True)
    p_add_note.add_argument("--deck", required=True)
    p_add_note.add_argument("--model", required=True)
    p_add_note.add_argument("--fields-json", required=True)
    p_add_note.add_argument("--note", default=None)
    p_add_note.add_argument("--anki-url", default=DEFAULT_ANKI_URL)
    p_add_note.add_argument("--tags", default="NaturalKana")
    p_add_note.add_argument("--allow-duplicate", action="store_true")
    p_add_note.add_argument("--dry-run", action="store_true")
    p_add_note.set_defaults(func=cmd_add_note)

    p_add = sub.add_parser("add-lapis", help="Optional helper: create a Japanese Lapis Anki note via AnkiConnect and mark history created")
    p_add.add_argument("--id", required=True)
    p_add.add_argument("--deck", required=True)
    p_add.add_argument("--model", default="Lapis")
    p_add.add_argument("--fields-json", default=None)
    p_add.add_argument("--expression", default=None)
    p_add.add_argument("--target-surface", default=None)
    p_add.add_argument("--card-type", choices=list(CARD_TYPE_TO_FIELD.keys()), default=None)
    p_add.add_argument("--use-yomitan", action="store_true", help="Optionally enrich fields via Yomitan API (skips gracefully if unreachable unless --require-yomitan is set)")
    p_add.add_argument("--require-yomitan", action="store_true", help="Fail if --use-yomitan is set and Yomitan API is unreachable")
    p_add.add_argument("--yomitan-url", default=DEFAULT_YOMITAN_URL)
    p_add.add_argument("--anki-url", default=DEFAULT_ANKI_URL)
    p_add.add_argument("--tags", default="NaturalKana")
    p_add.add_argument("--allow-duplicate", action="store_true")
    p_add.add_argument("--dry-run", action="store_true")
    p_add.set_defaults(func=cmd_add_lapis)

    p_tsv = sub.add_parser("export-tsv", help="Export Lapis or custom-schema TSV with Anki headers")
    p_tsv.add_argument("--output", required=True)
    p_tsv.add_argument("--deck", default=None)
    p_tsv.add_argument("--model", default="Lapis")
    p_tsv.add_argument("--fields-order", default=None, help="Comma-separated custom column names (defaults to 22 Lapis fields)")
    p_tsv.add_argument("--status", choices=["pending", "created", "skipped", "ignored", "all"], default="pending")
    p_tsv.add_argument("--notes-json", default=None)
    p_tsv.add_argument("--tags", default="NaturalKana")
    p_tsv.add_argument("--mark-created", action="store_true")
    p_tsv.set_defaults(func=cmd_export_tsv)

    p_page = sub.add_parser("yomitan-page", help="Generate Yomitan-friendly HTML review page")
    p_page.add_argument("--status", choices=["pending", "created", "skipped", "ignored", "all"], default="pending")
    p_page.add_argument("--output", default=None)
    p_page.add_argument("--open", action="store_true")
    p_page.set_defaults(func=cmd_yomitan_page)

    p_mark = sub.add_parser("mark", help="Update an entry's card status in history.json")
    p_mark.add_argument("--id", required=True, help="Entry ID or comma-separated entry IDs")
    p_mark.add_argument("--status", choices=["pending", "created", "skipped", "ignored"], required=True)
    p_mark.add_argument("--anki-note-id", type=int, default=None)
    p_mark.add_argument("--note", default=None)
    p_mark.set_defaults(func=cmd_mark)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
