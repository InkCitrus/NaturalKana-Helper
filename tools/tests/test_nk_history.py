import base64
import http.server
import json
from pathlib import Path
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
                            "furigana-plain": "<ruby>気<rt>き</rt></ruby>がする",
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
        if action == "version":
            result = 6
        elif action == "deckNames":
            result = ["Default", "Japanese::Mining"]
        elif action == "modelNames":
            result = ["Basic", "Cloze", "Lapis"]
        elif action == "modelFieldNames":
            model_name = body["params"]["modelName"]
            if model_name == "Basic":
                result = ["Front", "Back"]
            elif model_name == "Cloze":
                result = ["Text", "Back Extra"]
            else:
                result = [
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
        elif action == "multi":
            results = []
            for item in body["params"]["actions"]:
                if item["action"] == "modelFieldNames":
                    model_name = item["params"]["modelName"]
                    if model_name == "Basic":
                        results.append(["Front", "Back"])
                    elif model_name == "Cloze":
                        results.append(["Text", "Back Extra"])
                    else:
                        results.append([
                            "Expression", "ExpressionFurigana", "ExpressionReading", "ExpressionAudio",
                            "SelectionText", "MainDefinition", "DefinitionPicture", "Sentence",
                            "SentenceFurigana", "SentenceAudio", "Picture", "Glossary", "Hint",
                            "IsWordAndSentenceCard", "IsClickCard", "IsSentenceCard", "IsAudioCard",
                            "PitchPosition", "PitchCategories", "Frequency", "FreqSort", "MiscInfo",
                        ])
            result = results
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
        self.history_path.write_text(
            json.dumps({"version": 1, "entries": [self.entry]}, ensure_ascii=False),
            encoding="utf-8",
        )
        MockAnkiHandler.requests_log = []

    def tearDown(self):
        self.tmp.cleanup()

    def test_schema_and_list(self):
        res = run_cli("--file", str(self.history_path), "schema")
        self.assertEqual(res.returncode, 0, res.stderr)
        schema = json.loads(res.stdout)
        self.assertEqual(len(schema["orderedFields"]), 22)
        self.assertIn("ExpressionFurigana", schema["orderedFields"])
        self.assertIn("MiscInfo", schema["orderedFields"])
        self.assertTrue(schema["yomitanAPI"]["optional"])
        self.assertIn("fallbackWhenUnreachable", schema["yomitanAPI"])
        self.assertIn("grammar_or_phrasing_card", schema["cardStrategies"])
        self.assertIn("vocabulary_or_idiom_card", schema["cardStrategies"])
        self.assertTrue(schema["cardStrategies"]["optional_japanese_lapis_card"]["optional"])

        res_list = run_cli("--file", str(self.history_path), "list", "--status", "pending")
        self.assertEqual(res_list.returncode, 0, res_list.stderr)
        payload = json.loads(res_list.stdout)
        self.assertEqual(payload["count"], 1)
        self.assertIn("原句：今日は雨が降るがする", payload["entries"][0]["suggestedMiscInfoHTML"])

    def test_yomitan_and_ankiconnect_add_lapis_end_to_end(self):
        yomitan_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockYomitanHandler)
        anki_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockAnkiHandler)
        y_thread = threading.Thread(target=yomitan_srv.serve_forever, daemon=True)
        a_thread = threading.Thread(target=anki_srv.serve_forever, daemon=True)
        y_thread.start()
        a_thread.start()
        try:
            y_url = f"http://127.0.0.1:{yomitan_srv.server_port}"
            a_url = f"http://127.0.0.1:{anki_srv.server_port}"

            lookup = run_cli(
                "--file", str(self.history_path),
                "yomitan-lookup", "気がする",
                "--yomitan-url", y_url,
                "--include-media",
                "--tokenize",
            )
            self.assertEqual(lookup.returncode, 0, lookup.stderr)
            lookup_data = json.loads(lookup.stdout)
            self.assertEqual(lookup_data["mainDefinitionMarker"], "single-glossary-jitendex")
            self.assertEqual(lookup_data["fields"][0]["furigana-plain"], "気[き]がする")
            self.assertIn("tokens", lookup_data)

            info = run_cli("--file", str(self.history_path), "anki-info", "--anki-url", a_url, "--model", "Lapis")
            self.assertEqual(info.returncode, 0, info.stderr)
            info_data = json.loads(info.stdout)
            self.assertIn("Lapis", info_data["matchingLapisModels"])

            add = run_cli(
                "--file", str(self.history_path),
                "add-lapis",
                "--id", "entry-001",
                "--deck", "Japanese::Mining",
                "--model", "Lapis",
                "--expression", "気がする",
                "--card-type", "sentence",
                "--use-yomitan",
                "--yomitan-url", y_url,
                "--anki-url", a_url,
                "--fields-json", json.dumps({"IsClickCard": "x", "Hint": "subj"}),
            )
            self.assertEqual(add.returncode, 0, add.stderr)
            add_data = json.loads(add.stdout)
            self.assertEqual(add_data["ankiNoteID"], 987654321)
            fields = add_data["fields"]
            self.assertEqual(fields["ExpressionFurigana"], "気[き]がする")
            self.assertEqual(fields["SentenceFurigana"], "")
            self.assertEqual(fields["Sentence"], "今日は雨が降る<b>気がする</b>")
            self.assertEqual(fields["MainDefinition"], "<div>to feel like</div>")
            self.assertEqual(fields["IsSentenceCard"], "x")
            self.assertEqual(fields["IsClickCard"], "")
            self.assertIn("原句：今日は雨が降るがする", fields["MiscInfo"])

            actions = [r["action"] for r in MockAnkiHandler.requests_log]
            self.assertIn("createDeck", actions)
            self.assertIn("storeMediaFile", actions)
            self.assertIn("addNote", actions)

            updated = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][0]
            self.assertEqual(updated["cardStatus"], "created")
            self.assertEqual(updated["ankiNoteID"], 987654321)
        finally:
            yomitan_srv.shutdown()
            anki_srv.shutdown()
            yomitan_srv.server_close()
            anki_srv.server_close()

    def test_unreachable_servers_fail_gracefully_with_json(self):
        # Bind and immediately close an ephemeral port so nothing is listening.
        import socket

        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            closed_port = sock.getsockname()[1]

        res_y = run_cli(
            "--file", str(self.history_path),
            "yomitan-lookup", "気がする",
            "--yomitan-url", f"http://127.0.0.1:{closed_port}",
        )
        self.assertEqual(res_y.returncode, 1)
        y_payload = json.loads(res_y.stdout)
        self.assertEqual(y_payload["error"], "yomitan_api_unreachable")
        self.assertTrue(y_payload["optional"])
        self.assertIn("optional", y_payload["hint"].lower())
        self.assertNotIn("Traceback", res_y.stderr)

        res_a = run_cli(
            "--file", str(self.history_path),
            "anki-info",
            "--anki-url", f"http://127.0.0.1:{closed_port}",
        )
        self.assertEqual(res_a.returncode, 1)
        self.assertEqual(json.loads(res_a.stdout)["error"], "ankiconnect_unreachable")
        self.assertNotIn("Traceback", res_a.stderr)

    def test_add_lapis_degrades_gracefully_without_yomitan_unless_required(self):
        import socket

        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            closed_port = sock.getsockname()[1]

        anki_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockAnkiHandler)
        a_thread = threading.Thread(target=anki_srv.serve_forever, daemon=True)
        a_thread.start()
        try:
            a_url = f"http://127.0.0.1:{anki_srv.server_port}"
            y_url = f"http://127.0.0.1:{closed_port}"

            # Default --use-yomitan succeeds gracefully when Yomitan API is unreachable.
            res_ok = run_cli(
                "--file", str(self.history_path),
                "add-lapis",
                "--id", "entry-001",
                "--deck", "Japanese::Mining",
                "--model", "Lapis",
                "--use-yomitan",
                "--yomitan-url", y_url,
                "--anki-url", a_url,
            )
            self.assertEqual(res_ok.returncode, 0, res_ok.stderr)
            ok_payload = json.loads(res_ok.stdout)
            self.assertFalse(ok_payload["yomitanUsed"])
            self.assertEqual(ok_payload["yomitanSkipped"], "yomitan_api_unreachable")
            self.assertEqual(ok_payload["fields"]["Expression"], "気がする")

            # Passing --require-yomitan fails hard with yomitan_api_unreachable.
            res_req = run_cli(
                "--file", str(self.history_path),
                "add-lapis",
                "--id", "entry-001",
                "--deck", "Japanese::Mining",
                "--model", "Lapis",
                "--use-yomitan",
                "--require-yomitan",
                "--yomitan-url", y_url,
                "--anki-url", a_url,
            )
            self.assertEqual(res_req.returncode, 1)
            req_payload = json.loads(res_req.stdout)
            self.assertEqual(req_payload["error"], "yomitan_api_unreachable")
            self.assertTrue(req_payload["optional"])
        finally:
            anki_srv.shutdown()
            anki_srv.server_close()

    def test_export_tsv_yomitan_page_and_mark(self):
        tsv_path = Path(self.tmp.name) / "lapis.tsv"
        res_tsv = run_cli(
            "--file", str(self.history_path),
            "export-tsv",
            "--output", str(tsv_path),
            "--deck", "Japanese::Mining",
            "--model", "Lapis",
            "--tags", "NaturalKana,mining",
        )
        self.assertEqual(res_tsv.returncode, 0, res_tsv.stderr)
        lines = tsv_path.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[0], "#separator:tab")
        self.assertEqual(lines[1], "#html:true")
        self.assertEqual(lines[2], "#notetype:Lapis")
        self.assertEqual(lines[3], "#deck:Japanese::Mining")
        self.assertEqual(lines[4], "#tags column:23")
        cols = lines[5].split("\t")
        self.assertEqual(len(cols), 23)
        self.assertEqual(cols[0], "気がする")
        self.assertEqual(cols[7], "今日は雨が降る<b>気がする</b>")
        self.assertEqual(cols[8], "")
        self.assertEqual(cols[22], "NaturalKana mining")

        html_path = Path(self.tmp.name) / "review.html"
        res_html = run_cli(
            "--file", str(self.history_path),
            "yomitan-page",
            "--status", "pending",
            "--output", str(html_path),
        )
        self.assertEqual(res_html.returncode, 0, res_html.stderr)
        html_text = html_path.read_text(encoding="utf-8")
        self.assertIn('<p class="sentence" lang="ja">今日は雨が降る<b>気がする</b></p>', html_text)

        res_mark = run_cli(
            "--file", str(self.history_path),
            "mark",
            "--id", "entry-001",
            "--status", "skipped",
            "--note", "Already in deck",
        )
        self.assertEqual(res_mark.returncode, 0, res_mark.stderr)
        updated = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][0]
        self.assertEqual(updated["cardStatus"], "skipped")
        self.assertEqual(updated["note"], "Already in deck")

    def test_ignored_status_alias(self):
        res_mark = run_cli(
            "--file", str(self.history_path),
            "mark",
            "--id", "entry-001",
            "--status", "ignored",
        )
        self.assertEqual(res_mark.returncode, 0, res_mark.stderr)
        updated = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][0]
        self.assertEqual(updated["cardStatus"], "skipped")

        res_ignored = run_cli("--file", str(self.history_path), "list", "--status", "ignored")
        self.assertEqual(res_ignored.returncode, 0, res_ignored.stderr)
        self.assertEqual(json.loads(res_ignored.stdout)["count"], 1)

        res_pending = run_cli("--file", str(self.history_path), "list", "--status", "pending")
        self.assertEqual(res_pending.returncode, 0, res_pending.stderr)
        self.assertEqual(json.loads(res_pending.stdout)["count"], 0)

    def test_multi_id_mark_and_yomitan_done_button(self):
        second = dict(self.entry)
        second["id"] = "entry-002"
        second["acceptedText"] = "明日は晴れる気がする"
        self.history_path.write_text(
            json.dumps({"version": 1, "entries": [self.entry, second]}, ensure_ascii=False),
            encoding="utf-8",
        )
        res_mark = run_cli(
            "--file", str(self.history_path),
            "mark",
            "--id", "entry-001,entry-002",
            "--status", "ignored",
        )
        self.assertEqual(res_mark.returncode, 0, res_mark.stderr)
        payload = json.loads(res_mark.stdout)
        self.assertEqual(payload["count"], 2)
        self.assertEqual(payload["entry"]["cardStatus"], "skipped")
        entries = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"]
        self.assertTrue(all(e["cardStatus"] == "skipped" for e in entries))

        html_path = Path(self.tmp.name) / "review_done.html"
        res_html = run_cli(
            "--file", str(self.history_path),
            "yomitan-page",
            "--status", "all",
            "--output", str(html_path),
        )
        self.assertEqual(res_html.returncode, 0, res_html.stderr)
        html_text = html_path.read_text(encoding="utf-8")
        self.assertIn('data-done-for="entry-001"', html_text)
        self.assertIn("nk_yomitan_done", html_text)

    def test_list_ids_all_models_add_note_and_custom_tsv(self):
        second = dict(self.entry)
        second["id"] = "entry-002"
        second["acceptedText"] = "明日は晴れる気がする"
        self.history_path.write_text(
            json.dumps({"version": 1, "entries": [self.entry, second]}, ensure_ascii=False),
            encoding="utf-8",
        )

        # list --ids returns exact requested IDs in requested order.
        res_ids = run_cli("--file", str(self.history_path), "list", "--ids", "entry-002,entry-001")
        self.assertEqual(res_ids.returncode, 0, res_ids.stderr)
        listed = json.loads(res_ids.stdout)["entries"]
        self.assertEqual([e["id"] for e in listed], ["entry-002", "entry-001"])

        anki_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockAnkiHandler)
        a_thread = threading.Thread(target=anki_srv.serve_forever, daemon=True)
        a_thread.start()
        try:
            a_url = f"http://127.0.0.1:{anki_srv.server_port}"

            info = run_cli("--file", str(self.history_path), "anki-info", "--anki-url", a_url)
            self.assertEqual(info.returncode, 0, info.stderr)
            info_data = json.loads(info.stdout)
            self.assertEqual(info_data["modelFields"]["Basic"], ["Front", "Back"])
            self.assertEqual(info_data["modelFields"]["Cloze"], ["Text", "Back Extra"])
            self.assertIn("Lapis", info_data["modelFields"])

            # Invalid fields fail with structured expectedFields error.
            bad = run_cli(
                "--file", str(self.history_path),
                "add-note",
                "--id", "entry-001",
                "--deck", "Japanese::Grammar",
                "--model", "Basic",
                "--anki-url", a_url,
                "--fields-json", json.dumps({"WrongField": "oops"}),
            )
            self.assertEqual(bad.returncode, 1)
            bad_data = json.loads(bad.stdout)
            self.assertEqual(bad_data["error"], "invalid_model_fields")
            self.assertEqual(bad_data["expectedFields"], ["Front", "Back"])

            # Valid Basic note succeeds and stores ankiModel/ankiDeck/note.
            add = run_cli(
                "--file", str(self.history_path),
                "add-note",
                "--id", "entry-001",
                "--deck", "Japanese::Grammar",
                "--model", "Basic",
                "--anki-url", a_url,
                "--fields-json", json.dumps({"Front": "表达「感觉要下雨了」", "Back": "今日は雨が降る<b>気がする</b>"}),
                "--note", "主观推测用「気がする」",
            )
            self.assertEqual(add.returncode, 0, add.stderr)
            add_data = json.loads(add.stdout)
            self.assertEqual(add_data["model"], "Basic")
            self.assertEqual(add_data["deck"], "Japanese::Grammar")
            updated = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][0]
            self.assertEqual(updated["cardStatus"], "created")
            self.assertEqual(updated["ankiModel"], "Basic")
            self.assertEqual(updated["ankiDeck"], "Japanese::Grammar")
            self.assertEqual(updated["note"], "主观推测用「気がする」")
        finally:
            anki_srv.shutdown()
            anki_srv.server_close()

        # Flexible TSV export with custom field order.
        tsv_path = Path(self.tmp.name) / "basic.tsv"
        res_tsv = run_cli(
            "--file", str(self.history_path),
            "export-tsv",
            "--output", str(tsv_path),
            "--deck", "Japanese::Grammar",
            "--model", "Basic",
            "--fields-order", "Front,Back",
            "--notes-json", json.dumps([
                {"id": "entry-002", "fields": {"Front": "Q", "Back": "A"}, "tags": ["grammar"]},
            ]),
            "--mark-created",
        )
        self.assertEqual(res_tsv.returncode, 0, res_tsv.stderr)
        lines = tsv_path.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[2], "#notetype:Basic")
        self.assertEqual(lines[4], "#tags column:3")
        self.assertEqual(lines[5], "Q\tA\tgrammar")
        updated2 = json.loads(self.history_path.read_text(encoding="utf-8"))["entries"][1]
        self.assertEqual(updated2["cardStatus"], "created")
        self.assertEqual(updated2["ankiModel"], "Basic")


if __name__ == "__main__":
    unittest.main()
