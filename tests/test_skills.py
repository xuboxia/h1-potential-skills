import json, os, sys, subprocess, tempfile, unittest
from pathlib import Path

project = Path(__file__).resolve().parents[1]
subjects = project / "skills"


def call(*args, ok=True):
    p = subprocess.run([sys.executable, *args], text=True, capture_output=True)
    if (p.returncode == 0) != ok:
        raise AssertionError(p.stderr + p.stdout)
    return p.stdout.strip()


class Practice(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.before = os.environ.get("H1_HOME")
        os.environ["H1_HOME"] = str(self.home / "data")
        self.script = subjects / "h1-fnce30001" / "scripts" / "study.py"

    def tearDown(self):
        if self.before is None:
            os.environ.pop("H1_HOME")
        else:
            os.environ["H1_HOME"] = self.before

    def cli(self, *args, **kw):
        return call(self.script, *args, **kw)

    def test_all_subjects(self):
        n = 0
        for d in subjects.glob("h1-*"):
            x = json.loads(call(d / "scripts" / "study.py", "verify"))
            self.assertEqual(d.name, "h1-" + x["verified"].lower())
            self.assertGreater(x["items"], 0)
            n += x["items"]
        self.assertEqual(n, 136)

    def test_walkthrough_in_every_installed_subject(self):
        dst = self.home / "installed"
        for d in sorted(subjects.glob("h1-*")):
            with self.subTest(name=d.name):
                code = d.name[3:].upper()
                call(project / "install.py", code, "--destination", dst)
                installed = dst / d.name
                script = installed / "scripts/study.py"
                items = [
                    json.loads(row)
                    for row in (installed / "references/questions.jsonl").read_text().splitlines()
                ]
                examples = [q for q in items if "coachingExample" in q]
                self.assertEqual(len(examples), 1)
                sample = examples[0]
                call(script, "language", "zh-Hans", "--questions", "en")
                before = json.loads(call(script, "next", "--topic", sample["topicId"]))
                self.assertEqual(before["item"]["coachingExample"], sample["coachingExample"]["en"])
                self.assertNotIn("exampleFeedback", before["item"])
                self.assertNotIn("reviewCue", before["item"])
                localized = json.loads(call(script, "--questions-lang", "zh", "resume"))
                self.assertEqual(before["ticket"], localized["ticket"])
                self.assertEqual(localized["item"]["coachingExample"], sample["coachingExample"]["zh"])
                guide = json.loads(call(script, "guide", before["ticket"]))
                self.assertTrue(guide["exampleFeedback"])
                self.assertTrue(guide["reviewCue"])
                self.assertEqual(guide["displayLanguage"], "zh-Hans")
                call(script, "mark", before["ticket"], "miss", "--note", "A < B")
                call(script, "learn", sample["topicId"], "--basis", "Explained the first error with help")
                report = Path(call(script, "report")).read_text()
                self.assertIn("A &lt; B", report)
                self.assertNotIn("topic/recall-", report)
                self.assertNotIn(str(self.home), report)
                self.assertIn("学习进度", report)
                self.assertEqual(len(json.loads(call(script, "mistakes"))), 1)
                retry = json.loads(call(script, "next", "--mode", "review"))
                self.assertEqual(retry["item"]["key"], sample["key"])
                call(script, "mark", retry["ticket"], "independent")
                self.assertEqual(json.loads(call(script, "mistakes")), [])
        self.assertEqual(len(list(dst.glob("h1-*"))), 11)

    def test_resume_and_retest(self):
        x = json.loads(self.cli("next"))
        self.assertEqual(json.loads(self.cli("resume")), x)
        self.assertNotIn("answer", x["item"])
        self.cli("mark", x["ticket"], "miss", "--note", "<line>")
        self.cli("mark", x["ticket"], "independent", ok=False)
        self.assertIn("&lt;line&gt;", Path(self.cli("report")).read_text())
        r = json.loads(self.cli("next", "--mode", "review"))
        self.assertEqual(x["item"], r["item"])
        self.assertNotEqual(x["ticket"], r["ticket"])
        result = self.cli("mark", r["ticket"], "independent")
        self.assertIn("1/11", result)
        self.assertEqual(json.loads(self.cli("mistakes")), [])
        self.assertIn("0/11", self.cli("--profile", "fresh", "status"))

    def test_retry_rotation(self):
        first = json.loads(self.cli("next"))
        self.cli("mark", first["ticket"], "miss")
        other = json.loads(self.cli("next"))
        self.cli("mark", other["ticket"], "miss")
        retry = json.loads(self.cli("next", "--mode", "review"))
        self.assertEqual(first["item"], retry["item"])
        self.cli("mark", retry["ticket"], "assisted")
        self.assertEqual(json.loads(self.cli("next", "--mode", "review"))["item"], other["item"])

    def test_link_version(self):
        f = self.home / "tutorial.md"
        f.write_text("Q1. Explain discounting.")
        src = self.cli("attach", "tutorial", str(f))
        self.cli("link", "W1", src, "Q1")
        x = json.loads(self.cli("next", "--mode", "linked"))
        self.assertEqual(x["item"]["locator"], "Q1")
        f.write_text("Replacement")
        self.cli("source", src, ok=False)
        self.cli("resume", ok=False)

    def test_language_scope_and_continuity(self):
        lang = json.loads(self.cli("--lang", "zh-CN", "language"))
        self.assertIsNone(lang["saved"])
        self.assertEqual(lang["progress"], "zh-Hans")
        self.cli("language", "zh", "--questions", "en")
        start = json.loads(self.cli("next"))
        self.assertEqual(start["item"]["promptLanguage"], "en")
        self.assertIn("学习进度", self.cli("status"))
        self.assertIn("学习进度", call(subjects / "h1-mast20006/scripts/study.py", "status"))
        self.assertIsNone(json.loads(self.cli("--profile", "other", "language"))["saved"])
        self.assertIn("Learning", self.cli("--progress-lang", "en", "status"))
        self.assertIn("学习进度", self.cli("status"))
        self.cli("language", "--questions", "follow")
        again = json.loads(self.cli("resume"))
        self.assertEqual(again["ticket"], start["ticket"])
        self.assertEqual(again["item"]["revision"], start["item"]["revision"])
        self.assertNotEqual(again["item"]["prompt"], start["item"]["prompt"])
        self.cli("mark", start["ticket"], "independent")
        self.cli("language", "auto")
        self.assertIsNone(json.loads(self.cli("language"))["saved"])
        self.assertIn("1/11", self.cli("--lang", "en", "status"))

    def test_display_languages_and_html(self):
        self.cli("language", "zh-TW")
        self.assertIn("學習進度", self.cli("status"))
        page = Path(self.cli("report")).read_text()
        self.assertIn('lang="zh-Hant"', page)
        self.assertIn("複習進度", page)
        self.assertNotIn("Learning ·", page)
        self.assertIn('dir="rtl"', Path(self.cli("--lang", "ar", "report")).read_text())
        self.assertIn("Aprendizaje", self.cli("--lang", "es-MX", "status"))
        self.cli("language", "--questions", "original", "--explanations", "ja", "--progress", "fr")
        info = json.loads(self.cli("language"))
        self.assertEqual(
            [info[k] for k in ("questions", "explanations", "progress")], ["original", "ja", "fr"]
        )
        self.cli("language", "../en", ok=False)

    def test_catalog_fallback_and_escaping(self):
        settings = json.loads(self.cli("--lang", "nl", "language"))
        self.assertIsNone(settings["progressLabels"])
        d = json.loads(self.cli("--lang", "nl", "language", "--template"))
        d["labels"]["learn"] = "Leerprogressie"
        d["titles"]["course"] = "<label>"
        p = self.home / "nl.json"
        p.write_text(json.dumps(d))
        self.cli("--lang", "nl", "language", "--catalog", str(p))
        self.assertIn("Leerprogressie", self.cli("--lang", "nl", "status"))
        self.assertIn("&lt;label&gt;", Path(self.cli("--lang", "nl", "report")).read_text())
        self.cli("--lang", "de", "language", "--catalog", str(p), ok=False)
        self.assertIn("Learning", self.cli("--lang", "en", "status"))

    def test_install(self):
        dst = self.home / "skills"
        args = [project / "install.py", "FNCE30001", "--destination", dst]
        call(*args, "--check")
        self.assertFalse(dst.exists())
        call(*args)
        self.assertTrue((dst / "h1-fnce30001" / "SKILL.md").is_file())
        call(*args, ok=False)
        call(project / "install.py", "../path", "--destination", dst, ok=False)


if __name__ == "__main__":
    unittest.main()
