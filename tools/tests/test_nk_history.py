import base64
import http.server
import json
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import unittest

CLI = Path(__file__).resolve().parents[1] / "nk_history.py"


class MockYomitanHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        return

    def _send_json(self, obj, status=200):
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length).decode("utf-8") or "{}")
        if self.path == "/ankiCardFormats":
            self._send_json({"formats": [{"fields": {"MainDefinition": "{single-glossary-jitendex}"}}]})
        elif self.path == "/ankiFields":
            self._send_json(
                {
                    "fields": [
                        {
                            "expression": body.get("text", "気がする"),
                            "furigana-plain": "<ruby>気<rp>(</rp><rt>き</rt><rp>)</rp></ruby>がする",
                            "reading": "きがする",
                            "audio": "[sound:demo.mp3]",
                            "single-glossary-jitendex": "<div>to feel like</div>",
                            "glossary": "<div>full glossary</div>",
                            "pitch-accent-positions": "0",
                            "pitch-accent-categories": "heiban",
                            "frequencies": "1200",
                            "frequency-harmonic-rank": "1200",
                        }
                    ],
                    "audioMedia": [
                        {
                            "ankiFilename": "demo.mp3",
                            "content": base64.b64encode(b"ID3demo").decode("ascii"),
                        }
                    ],
                    "dictionaryMedia": [],
                }
            )
        elif self.path == "/tokenize":
            self._send_json([{"index": 0, "content": [[{"text": "気がする"}]]}])
        else:
            self._send_json({"error": "not_found"}, status=404)


class MockAnkiHandler(http.server.BaseHTTPRequestHandler):
    requests_log = []

    def log_message(self, format, *args):
        return

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length).decode("utf-8") or "{}")
        self.requests_log.append(body)
        action = body.get("action")
        models_map = {
            "Basic": ["Front", "Back"],
            "Cloze": ["Text", "Back Extra"],
            "CustomJA": ["Expression", "ExpressionFurigana", "Sentence", "MiscInfo"],
        }
        if action == "version":
            result = 6
        elif action == "deckNames":
            result = ["Default", "Japanese::Mining"]
        elif action == "modelNames":
            result = list(models_map.keys())
        elif action == "modelFieldNames":
            result = models_map.get(body["params"]["modelName"], [])
        elif action == "multi":
            result = [models_map.get(item["params"]["modelName"], []) for item in body["params"]["actions"]]
        elif action == "createDeck":
            result = 1
        elif action == "storeMediaFile":
            result = body["params"]["filename"]
        elif action == "addNote":
            result = 987654321
        else:
            data = json.dumps({"result": None, "error": f"unknown action {action}"}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(data)
            return
        data = json.dumps({"result": result, "error": None}).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def run_cli(*args):
    return subprocess.run(
        [sys.executable, str(CLI), *args],
        capture_output=True,
        text=True,
        check=False,
    )


class HistoryCLITests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.history_path = Path(self.tmp.name) / "history.json"
        self.entry = {
            "id": "entry-001",
            "createdAt": "2026-12-20T05:00:00Z",
            "language": "japanese",
            "sourceApp": "com.example.editor",
            "sourceKind": "polish",
            "originalDraft": "今日は雨が降るがする",
            "acceptedText": "今日は雨が降る気がする",
            "register": "casual",
            "segments": [
                {"text": "今日は雨が降る", "changed": False},
                {"text": "気がする", "changed": True},
            ],
            "changedSpans": ["気がする"],
            "highlightedSentenceHTML": "今日は雨が降る<b>気がする</b>",
            "draftReading": "今天可能会下雨",
            "explanation": "主观推测用「気がする」。",
            "alternatives": [],
            "cardStatus": "pending",
        }
        self.entry2 = dict(self.entry, id="entry-002", acceptedText="明日は晴れる気がする")
        self.history_path.write_text(
            json.dumps({"version": 1, "entries": [self.entry, self.entry2]}, ensure_ascii=False),
            encoding="utf-8",
        )
        MockAnkiHandler.requests_log = []

    def tearDown(self):
        self.tmp.cleanup()

    def test_list_ids_and_ignored_alias(self):
        res_ids = run_cli("--file", str(self.history_path), "list", "--ids", "entry-002,entry-001")
        self.assertEqual(res_ids.returncode, 0, res_ids.stderr)
        payload = json.loads(res_ids.stdout)
        self.assertEqual([e["id"] for e in payload["entries"]], ["entry-002", "entry-001"])
        self.assertIn("原句：今日は雨が降るがする", payload["entries"][1]["suggestedMiscInfoHTML"])

        res_mark = run_cli("--file", str(self.history_path), "mark", "--id", "entry-001,entry-002", "--status", "ignored", "--note", "Known")
        self.assertEqual(res_mark.returncode, 0, res_mark.stderr)
        self.assertEqual(json.loads(res_mark.stdout)["count"], 2)

        res_ignored = run_cli("--file", str(self.history_path), "list", "--status", "ignored")
        self.assertEqual(json.loads(res_ignored.stdout)["count"], 2)
        res_pending = run_cli("--file", str(self.history_path), "list", "--status", "pending")
        self.assertEqual(json.loads(res_pending.stdout)["count"], 0)

    def test_yomitan_lookup_and_generic_add_note_with_media_and_furigana_sanitization(self):
        yomitan_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockYomitanHandler)
        anki_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockAnkiHandler)
        threading.Thread(target=yomitan_srv.serve_forever, daemon=True).start()
        threading.Thread(target=anki_srv.serve_forever, daemon=True).start()
        try:
            y_url = f"http://127.0.0.1:{yomitan_srv.server_port}"
            a_url = f"http://127.0.0.1:{anki_srv.server_port}"

            lookup = run_cli("--file", str(self.history_path), "yomitan-lookup", "気がする", "--yomitan-url", y_url, "--include-media", "--tokenize")
            self.assertEqual(lookup.returncode, 0, lookup.stderr)
            lookup_data = json.loads(lookup.stdout)
            self.assertEqual(lookup_data["mainDefinitionMarker"], "single-glossary-jitendex")
            self.assertEqual(lookup_data["fields"][0]["furigana-plain"], "気[き]がする")
            self.assertIn("tokens", lookup_data)

            info = run_cli("--file", str(self.history_path), "anki-info", "--anki-url", a_url)
            self.assertEqual(info.returncode, 0, info.stderr)
            info_data = json.loads(info.stdout)
            self.assertEqual(info_data["modelFields"]["Basic"], ["Front", "Back"])
            self.assertEqual(info_data["modelFields"]["Cloze"], ["Text", "Back Extra"])

            bad = run_cli(
                "--file", str(self.history_path),
                "add-note", "--id", "entry-001", "--deck", "Japanese::Mining", "--model", "Basic",
                "--anki-url", a_url, "--fields-json", json.dumps({"Unknown": "oops"}),
            )
            self.assertEqual(bad.returncode, 1)
            self.assertEqual(json.loads(bad.stdout)["error"], "invalid_model_fields")

            media_json = json.dumps([{"filename": "demo.mp3", "data": base64.b64encode(b"ID3").decode("ascii")}])
            ok = run_cli(
                "--file", str(self.history_path),
                "add-note", "--id", "entry-001", "--deck", "Japanese::Mining", "--model", "CustomJA",
                "--anki-url", a_url,
                "--fields-json", json.dumps({
                    "Expression": "気がする",
                    "ExpressionFurigana": "<ruby>気<rp>(</rp><rt>き</rt><rp>)</rp></ruby>がする",
                    "Sentence": "今日は雨が降る<b>気がする</b>",
                    "MiscInfo": "原句：今日は雨が降るがする",
                }),
                "--media-json", media_json,
                "--note", "Subjective feeling",
            )
            self.assertEqual(ok.returncode, 0, ok.stderr)
            payload = json.loads(ok.stdout)
            self.assertEqual(payload["ankiNoteID"], 987654321)
            self.assertEqual(payload["fields"]["ExpressionFurigana"], "気[き]がする")

            actions = [r["action"] for r in MockAnkiHandler.requests_log]
            self.assertIn("createDeck", actions)
            self.assertIn("storeMediaFile", actions)
            self.assertIn("addNote", actions)

            updated = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][0]
            self.assertEqual(updated["cardStatus"], "created")
            self.assertEqual(updated["ankiModel"], "CustomJA")
            self.assertEqual(updated["ankiDeck"], "Japanese::Mining")
            self.assertEqual(updated["note"], "Subjective feeling")
        finally:
            yomitan_srv.shutdown()
            anki_srv.shutdown()
            yomitan_srv.server_close()
            anki_srv.server_close()

    def test_unreachable_servers_fail_gracefully(self):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            closed_port = sock.getsockname()[1]

        res_y = run_cli("--file", str(self.history_path), "yomitan-lookup", "気がする", "--yomitan-url", f"http://127.0.0.1:{closed_port}")
        self.assertEqual(res_y.returncode, 1)
        y_data = json.loads(res_y.stdout)
        self.assertEqual(y_data["error"], "yomitan_api_unreachable")
        self.assertTrue(y_data["optional"])

        res_a = run_cli("--file", str(self.history_path), "anki-info", "--anki-url", f"http://127.0.0.1:{closed_port}")
        self.assertEqual(res_a.returncode, 1)
        self.assertEqual(json.loads(res_a.stdout)["error"], "ankiconnect_unreachable")

    def test_export_tsv_default_and_custom_schema(self):
        tsv_default = Path(self.tmp.name) / "basic.tsv"
        res_def = run_cli("--file", str(self.history_path), "export-tsv", "--output", str(tsv_default), "--deck", "Study", "--tags", "NaturalKana,ja")
        self.assertEqual(res_def.returncode, 0, res_def.stderr)
        lines = tsv_default.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[0], "#separator:tab")
        self.assertEqual(lines[2], "#notetype:Basic")
        self.assertEqual(lines[4], "#tags column:3")
        cols = lines[5].split("\t")
        self.assertEqual(cols[0], "今日は雨が降るがする")
        self.assertIn("今日は雨が降る<b>気がする</b>", cols[1])
        self.assertEqual(cols[2], "NaturalKana ja")

        tsv_custom = Path(self.tmp.name) / "custom.tsv"
        notes = [{"id": "entry-001", "fields": {"Expression": "気がする", "ExpressionFurigana": "<ruby>気<rt>き</rt></ruby>がする", "Back": "feel like"}}]
        res_cust = run_cli(
            "--file", str(self.history_path),
            "export-tsv", "--output", str(tsv_custom), "--model", "Custom",
            "--notes-json", json.dumps(notes, ensure_ascii=False),
            "--mark-created",
        )
        self.assertEqual(res_cust.returncode, 0, res_cust.stderr)
        c_lines = tsv_custom.read_text(encoding="utf-8").splitlines()
        self.assertEqual(c_lines[3], "#tags column:4")
        c_cols = c_lines[4].split("\t")
        self.assertEqual(c_cols[1], "気[き]がする")
        updated = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][0]
        self.assertEqual(updated["cardStatus"], "created")
        self.assertEqual(updated["ankiModel"], "Custom")

    def test_legacy_commands_removed(self):
        for removed in ("add-lapis", "yomitan-page", "schema"):
            res = run_cli("--file", str(self.history_path), removed)
            self.assertNotEqual(res.returncode, 0)


if __name__ == "__main__":
    unittest.main()
