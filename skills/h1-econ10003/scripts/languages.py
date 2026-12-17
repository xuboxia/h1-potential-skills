"""Profile-wide display preferences. Keep the original source, scores and IDs language neutral."""

import json, locale, os, re, sqlite3
from pathlib import Path

FIELDS = ("questions", "explanations", "progress")


def tag(value):
    value = value.strip().lower().replace("_", "-")
    if not re.fullmatch("[a-z]{2,3}(-[a-z0-9]{2,8})*", value):
        raise SystemExit("Use a language tag such as en, es, zh-Hans or zh-Hant.")
    parts = value.split("-")
    if parts[0] == "zh":
        if (
            "hant" in parts
            or any(region in parts for region in ["tw", "hk", "mo"])
            and "hans" not in parts
        ):
            return "zh-Hant"
        return "zh-Hans"
    return "-".join(
        [parts[0]]
        + [s.upper() if len(s) == 2 else s.title() if len(s) == 4 else s for s in parts[1:]]
    )


def system_tag():
    for key in ["H1_LANG", "LC_ALL", "LC_MESSAGES", "LANGUAGE", "LANG"]:
        text = os.environ.get(key, "").split(":")[0].split(".")[0].split("@")[0]
        if text and text.upper() not in ("C", "POSIX"):
            try:
                return tag(text)
            except SystemExit:
                pass
    try:
        return tag(locale.getlocale()[0] or "en")
    except (SystemExit, ValueError):
        return "en"


def arguments(parser, sub):
    parser.add_argument("--lang", help="Temporary base language for this call")
    p = sub.add_parser("language", help="Inspect, save or reset profile language preferences")
    p.add_argument("tag", nargs="?", help="Language tag, or auto to clear all overrides")
    for f in FIELDS:
        parser.add_argument("--" + f + "-lang", help="Temporary " + f + " language")
        p.add_argument("--" + f, help="Language tag, or follow to inherit the base")
    mode = p.add_mutually_exclusive_group()
    mode.add_argument("--template", action="store_true", help="Get local report translation fields")
    mode.add_argument(
        "--catalog", type=Path, help="Register translated labels from a local JSON file"
    )


def check_dict(obj, keys):
    if (
        not isinstance(obj, dict)
        or set(obj) != set(keys)
        or any(
            not isinstance(v, str) or not v.strip() or len(v) > 320 or not v.isprintable()
            for v in obj.values()
        )
    ):
        raise SystemExit("Invalid or incomplete display labels. Use language --template.")
    return obj


def part(f, v):
    if v == "original" and f == "questions":
        return v
    return tag(v)


class Language:
    def __init__(self, root, args, course, data):
        self.course = course
        self.code = course["code"]
        self.data = data
        self.titles = {t["id"]: t["title"] for t in course["topics"]}
        self.ui = json.loads((data / "ui.json").read_text(encoding="utf8"))
        self.local = json.loads((data / "locales.json").read_text(encoding="utf8"))
        self.catalogs = {}
        path = root / "preferences.sqlite3"
        db = sqlite3.connect(path, timeout=8)
        with db:
            db.execute(
                "CREATE TABLE IF NOT EXISTS settings(name TEXT PRIMARY KEY,value TEXT NOT NULL)"
            )
            db.execute("BEGIN IMMEDIATE")

            def load(k):
                r = db.execute("SELECT value FROM settings WHERE name=?", (k,)).fetchone()
                return json.loads(r[0]) if r else {}

            def save(k, v):
                db.execute(
                    "INSERT OR REPLACE INTO settings VALUES(?,?)",
                    (k, json.dumps(v, ensure_ascii=False)),
                )

            prefs = load("language")
            if args.cmd == "language":
                updates = {f: getattr(args, f) for f in FIELDS if getattr(args, f) is not None}
                if (args.catalog or args.template) and (args.tag is not None or updates):
                    raise SystemExit(
                        "Change preferences separately from importing a label catalog."
                    )
                if args.tag is not None:
                    prefs = {} if args.tag == "auto" else {"language": tag(args.tag)}
                for f, v in updates.items():
                    if v == "follow":
                        prefs.pop(f, None)
                    else:
                        prefs[f] = part(f, v)
                if args.tag is not None or updates:
                    save("language", prefs)
            self.saved = prefs.get("language")
            self.effective = tag(args.lang) if args.lang else (self.saved or system_tag())
            for f in FIELDS:
                once = getattr(args, f + "_lang")
                setattr(self, f, part(f, once) if once else prefs.get(f, self.effective))
            self.overrides = {f: prefs[f] for f in FIELDS if f in prefs}
            self.progress_key = self.resolve(self.progress, self.ui)
            if args.cmd == "language" and args.catalog:
                doc = json.loads(args.catalog.read_text(encoding="utf8"))
                if doc.get("language") != self.progress or doc.get("course") != self.code:
                    raise SystemExit("Check the course and target display language.")
                check_dict(doc.get("labels"), self.ui["en"])
                check_dict(doc.get("titles"), {"course", *self.titles})
                save("ui/" + self.progress, doc["labels"])
                save("titles/" + self.code + "/" + self.progress, doc["titles"])
            self.labels = load("ui/" + self.progress) or self.ui.get(self.progress_key, {})
            for language in [self.questions, self.progress, self.explanations]:
                self.catalogs[language] = load("titles/" + self.code + "/" + language)
        db.close()

    @staticmethod
    def resolve(language, store):
        return language if language in store else language.split("-")[0]

    def local_data(self, language):
        return self.local.get(self.resolve(language, self.local), {})

    def text(self, key):
        return self.labels.get(key, self.ui["en"][key])

    @property
    def direction(self):
        return (
            "rtl" if self.progress.split("-")[0] in ["ar", "he", "fa", "ur", "ps", "yi"] else "ltr"
        )

    def title(self, tid="course", language=None):
        language = language or self.progress
        if tid in self.catalogs.get(language, {}):
            return self.catalogs[language][tid]
        data = self.local_data(language)
        if tid == "course":
            return data.get("title", self.course["title"])
        return data.get("topics", {}).get(tid, {}).get("title", self.titles.get(tid, tid))

    def info(self):
        return dict(
            saved=self.saved,
            effective=self.effective,
            overrides=self.overrides,
            questions=self.questions,
            explanations=self.explanations,
            progress=self.progress,
            progressLabels=self.progress if self.labels else None,
            localizedTitles=bool(
                self.catalogs[self.progress]
                or self.local_data(self.progress)
                or self.progress.split("-")[0] == "en"
            ),
            availableLabels=sorted(self.ui),
        )

    def template(self):
        return dict(
            language=self.progress,
            course=self.code,
            labels=self.labels or self.ui["en"],
            titles={k: self.title(k) for k in ["course", *self.titles]},
        )

    def question(self, raw):
        q = raw.copy()
        lang = self.questions
        data = self.local_data(lang)
        tid = q.get("topicId")
        if tid in self.titles and q.get("mode") in ["topic", "linked", "focus"]:
            q["topic"] = self.title(tid, lang)
        translated = data.get("items", {}).get(q["id"], {})
        text = translated.get("prompt")
        if self.course["edition"] == "starter" and q["mode"] == "topic" and lang != "original":
            text = data.get("topics", {}).get(tid, {}).get("recall")
        if lang == "zh-Hans" and q.get("promptTranslation"):
            text = q["promptTranslation"]
        if text:
            q["prompt"] = text
        q.pop("promptTranslation", None)
        if q.get("options"):
            opts = []
            for op in q["options"]:
                o = op.copy()
                s = o.pop("textTranslation", None)
                s = (s if lang == "zh-Hans" else None) or translated.get("options", {}).get(o["id"])
                if s:
                    o["text"] = s
                opts.append(o)
            q["options"] = opts
        if "coachingExample" in q:
            q["coachingExample"] = q["coachingExample"]["zh" if lang == "zh-Hans" else "en"]
            q["exampleLanguage"] = "zh-Hans" if lang == "zh-Hans" else "en"
        q["displayLanguage"] = lang
        q["promptLanguage"] = lang if text else "en"
        return q

    def feedback(self, answer):
        a = answer.copy()
        source = a.pop("translation", {}) or {}
        extras = {}
        file = self.data / "feedback-zh-Hant.json"
        if self.explanations == "zh-Hant" and file.is_file():
            extras = json.loads(file.read_text(encoding="utf8")).get(a["id"], {})
        if self.explanations != "zh-Hans":
            source = {}
        for k, v in {**source, **extras}.items():
            if v and k in {
                "explanation",
                "correctOptionText",
                "wrongAnswerExplanations",
                "stepByStep",
                "rubric",
            }:
                a["steps" if k == "stepByStep" and "steps" in a else k] = v
        if extras.get("correctAnswer") or source.get("correctAnswer"):
            a["answerTranslation"] = extras.get("correctAnswer") or source["correctAnswer"]
        for key in ("exampleFeedback", "reviewCue"):
            if key in a:
                a[key] = a[key]["zh" if self.explanations == "zh-Hans" else "en"]
        a["displayLanguage"] = self.explanations
        return a

    def content(self, obj):
        # Choose only actual bilingual leaves. IDs, scores and learner responses stay untouched.
        if isinstance(obj, dict):
            if set(obj) == {"zh", "en"}:
                return obj["zh" if self.explanations.startswith("zh-") else "en"]
            return {k: self.content(v) for k, v in obj.items()}
        if isinstance(obj, list):
            return [self.content(v) for v in obj]
        return obj
