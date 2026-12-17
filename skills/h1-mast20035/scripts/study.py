#!/usr/bin/env python3
"""Local study records. Python 3.9+, standard library. No network or model calls."""
import argparse, datetime as dt, hashlib, html, json, os, re, secrets, sqlite3, sys
from pathlib import Path

sys.dont_write_bytecode = True
import languages

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "references"


def read(name, fallback=None):
    p = DATA / name
    return json.loads(p.read_text(encoding="utf8")) if p.is_file() else fallback


def rows(name):
    p = DATA / name
    if p.exists():
        with p.open(encoding="utf8") as f:
            for line in f:
                if line.strip():
                    yield json.loads(line)


def show(obj):
    if cmd == "exam":
        obj = lang.content(obj)
    print(obj if isinstance(obj, str) else json.dumps(obj, ensure_ascii=False, indent=2))


def need(condition, msg):
    if not condition:
        raise SystemExit(msg)


def fingerprint(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for b in iter(lambda: f.read(1024 * 1024), b""):
            h.update(b)
    return h.hexdigest()


def bar(n, total):
    return (
        ("█" * (n * 12 // total) + "░" * (12 - n * 12 // total) + f"  {n}/{total}  {n*100//total}%")
        if total
        else "—  " + tr("empty")
    )


def today():
    return dt.date.today().isoformat()


def now():
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="microseconds")


course = read("course.json")
C = course["code"]
need(re.fullmatch("[A-Z]{4}[0-9]{5}", C), "Invalid subject")
need(course["edition"] in {"local", "starter"}, "Unsupported edition")
topics = {x["id"]: x["title"] for x in course["topics"]}
analysis = read("analysis.json", {})
papers = {p["id"]: p for p in read("papers.json", [])}
bank = {q["key"]: q for q in rows("questions.jsonl")}
materials = {m["id"]: m for m in read("materials.json", [])}
parser = argparse.ArgumentParser(description=C + " • H1 Potential")
parser.add_argument("--profile", default="default")
sub = parser.add_subparsers(dest="cmd", required=True)
languages.arguments(parser, sub)
for command in ["status", "topics", "papers", "report", "mistakes", "verify", "resume"]:
    sub.add_parser(command)
for command in ["exam", "sources", "past", "search"]:
    p = sub.add_parser(command)
    p.add_argument("term", nargs="?", default="")
    p.add_argument("--limit", type=int, default=25)
p = sub.add_parser("attach")
p.add_argument("kind", choices=["slides", "tutorial", "past-paper", "practice", "solution", "reference"])
p.add_argument("path", type=Path)
p = sub.add_parser("source")
p.add_argument("id")
p = sub.add_parser("link")
p.add_argument("topic")
p.add_argument("source")
p.add_argument("locator")
p.add_argument("--skill", default="")
p = sub.add_parser("learn")
p.add_argument("topic")
p.add_argument("--basis", required=True)
p = sub.add_parser("next")
p.add_argument("--mode", choices=["topic", "focus", "final", "lab", "linked", "review"])
p.add_argument("--topic")
p.add_argument("--id")
p.add_argument("--paper")
p = sub.add_parser("defer")
p.add_argument("ticket")
p = sub.add_parser("guide")
p.add_argument("ticket")
p = sub.add_parser("mark")
p.add_argument("ticket")
p.add_argument("outcome", choices=["independent", "assisted", "miss", "skipped"])
p.add_argument("--note", default="")
p = sub.add_parser("save")
p.add_argument("ticket")
p.add_argument("response", nargs="?")
p = sub.add_parser("handin")
p.add_argument("paper")
p = sub.add_parser("review-paper")
p.add_argument("paper")
p.add_argument("number", type=int)
p = sub.add_parser("score")
p.add_argument("paper")
p.add_argument("number", type=int)
p.add_argument("points", type=float)
p.add_argument("--note", default="")
args = parser.parse_args()
need(re.fullmatch(r"[a-zA-Z0-9_-]{1,48}", args.profile), "Use a short profile name")
cmd = args.cmd
default = (
    Path.home()
    / ("Library/Application Support" if sys.platform == "darwin" else ".local/share")
    / "h1-potential"
)
base = (
    Path(os.environ.get("H1_HOME", default)).expanduser().resolve() / args.profile / C / course["edition"]
)
need(base != ROOT and ROOT not in base.parents, "Keep progress outside the skill directory")
base.mkdir(mode=0o700, parents=True, exist_ok=True)
lang = languages.Language(base.parent.parent, args, course, DATA)
tr = lang.text
if cmd == "language":
    show(lang.template() if args.template else lang.info())
    sys.exit(0)
db = sqlite3.connect(base / "progress.sqlite3", timeout=8)
db.row_factory = sqlite3.Row
db.executescript(
    """
CREATE TABLE IF NOT EXISTS learned(topic TEXT PRIMARY KEY,basis TEXT,stamp TEXT);
CREATE TABLE IF NOT EXISTS files(id TEXT PRIMARY KEY,kind TEXT,path TEXT,digest TEXT);
CREATE TABLE IF NOT EXISTS links(id TEXT PRIMARY KEY,topic TEXT,source TEXT,locator TEXT,skill TEXT);
CREATE TABLE IF NOT EXISTS activity(ticket TEXT PRIMARY KEY,k TEXT,rev TEXT,outcome TEXT,note TEXT,stamp TEXT,due TEXT);
CREATE TABLE IF NOT EXISTS current(slot INTEGER PRIMARY KEY CHECK(slot=1),ticket TEXT,k TEXT,rev TEXT,paper TEXT,num INTEGER);
CREATE TABLE IF NOT EXISTS papers(id TEXT PRIMARY KEY,rev TEXT,submitted TEXT);
CREATE TABLE IF NOT EXISTS responses(paper TEXT,num INTEGER,k TEXT,body TEXT,score REAL,PRIMARY KEY(paper,num));
"""
)
db.execute("BEGIN IMMEDIATE")


def query(sql, *a):
    return db.execute(sql, a)


def one(sql, *a):
    return query(sql, *a).fetchone()


for f in query("SELECT * FROM files"):
    materials[f["id"]] = dict(
        id=f["id"],
        kind=f["kind"],
        file=f["path"],
        sha256=f["digest"],
        label=Path(f["path"]).name,
        external=True,
    )
for x in query("SELECT * FROM links ORDER BY rowid"):
    k = "linked/" + x["id"]
    bank[k] = dict(
        key=k,
        id=x["id"],
        topicId=x["topic"],
        mode="linked",
        topic=topics.get(x["topic"], x["topic"]),
        source=x["source"],
        locator=x["locator"],
        skill=x["skill"],
        revision=x["id"],
        prompt="Open this source at the listed location. Present only the question, withholding worked answers.",
    )


def matches(item, text):
    return text.casefold() in json.dumps(item, ensure_ascii=False).casefold()


def material(m):
    need(m in materials, "Unknown material ID")
    row = materials[m]
    path = Path(row["file"]) if row.get("external") else DATA / row["file"]
    need(
        path.is_file() and fingerprint(path) == row["sha256"],
        "Material missing or changed. Check the version before using it.",
    )
    return dict(path=str(path), kind=row["kind"], label=row["label"])


def paper_check(pid, create=False):
    need(pid in papers, "Choose a paper from papers")
    p = papers[pid]
    rev = hashlib.sha256(
        json.dumps(
            [p, [bank["mock/" + i]["revision"] for i in p["questionIds"]]], sort_keys=True
        ).encode()
    ).hexdigest()
    row = one("SELECT * FROM papers WHERE id=?", pid)
    need(
        not row or rev == row["rev"],
        "Paper changed. Keep your records and use the previous version to finish.",
    )
    if not row and create:
        query("INSERT INTO papers VALUES(?,?,NULL)", pid, rev)
    return p, bool(row and row["submitted"])


def getpending():
    r = one("SELECT * FROM current")
    if r:
        need(
            r["k"] in bank and r["rev"] == bank[r["k"]]["revision"],
            "Pending item changed. Use its original package or defer this ticket.",
        )
        if r["paper"]:
            paper_check(r["paper"])
    return r


def pending(ticket):
    r = getpending()
    need(r and r["ticket"] == ticket, "Stale ticket. Run resume.")
    return r


def present(r):
    q = lang.question(bank[r["k"]])
    if q.get("assetRefs"):
        q["assetPaths"] = [str(DATA / ref) for ref in q["assetRefs"]]
    if q["mode"] == "linked":
        q["material"] = material(q["source"])
    if r["paper"]:
        p = papers[r["paper"]]
        q.update(
            paper=r["paper"],
            number=r["num"],
            of=len(p["questionIds"]),
            points=p["marks"][r["num"] - 1],
        )
    show(dict(ticket=r["ticket"], item=q))


def solution(k):
    if k.startswith("linked/"):
        return {
            "instruction": "Use the linked source and verify independently. State where a marking guide is missing."
        }
    answer = next((s for s in rows("solutions.jsonl") if s["key"] == k), None)
    need(answer, "No solution in this version")
    if answer.get("solutionAssetRefs"):
        answer["solutionAssetPaths"] = [str(DATA / ref) for ref in answer["solutionAssetRefs"]]
    return lang.feedback(answer)


latest = {}
stale = set()
for ev in query("SELECT * FROM activity ORDER BY rowid"):
    k = ev["k"]
    if k in bank and bank[k]["revision"] == ev["rev"]:
        latest[k] = ev
    else:
        stale.add(k)
learned = {r["topic"] for r in query("SELECT * FROM learned")} & topics.keys()
regular = {k: q for k, q in bank.items() if q["mode"] != "mock"}


def review_queue():
    # A retry moves behind other items due on the same day. A repeated ID
    # retains the latest attempt, even if its other placement was in a mock.
    by_id = {bank[e["k"]]["id"]: e for e in sorted(latest.values(), key=lambda e: e["stamp"])}
    return [
        e["k"]
        for e in sorted(by_id.values(), key=lambda e: (e["due"], e["stamp"]))
        if e["outcome"] != "independent"
    ]


review = review_queue()
due = [k for k in review if latest[k]["due"] <= today()]


def metrics():
    ids = {q["id"] for q in bank.values()}
    attempted = {bank[k]["id"] for k, v in latest.items() if v["outcome"] != "skipped"}
    last_by_id = {bank[v["k"]]["id"]: v for v in sorted(latest.values(), key=lambda r: r["stamp"])}
    independent = {qid for qid, v in last_by_id.items() if v["outcome"] == "independent"}
    return [
        (tr("learn"), len(learned), len(topics)),
        (tr("revise"), len(independent), len(ids)),
        (tr("attempt"), len(attempted), len(ids)),
    ]


def status():
    lines = [C + "  " + lang.title()] + [name + "  " + bar(n, total) for name, n, total in metrics()]
    lines.append(
        f"{tr('queue')} {len(review)} · {tr('due')} {len(due)}  |  {tr('files')} {len(materials)}  |  {tr('papers')} {len(papers)}"
    )
    r = one("SELECT * FROM current")
    if r:
        lines.append(tr("pending") + " " + r["k"] + " · " + r["ticket"] + " · " + tr("resume"))
    active = query("SELECT id FROM papers WHERE submitted IS NULL").fetchall()
    for p in active:
        saved = one("SELECT count(*) AS n FROM responses WHERE paper=?", p["id"])["n"]
        lines.append(f"{tr('active')} · {p['id']} · {tr('saved')} {saved}")
    if stale:
        lines.append(f"{tr('legacy')} · {len(stale)}")
    return "\n".join(lines)


def record(ticket, k, result, note):
    d = (dt.date.today() + dt.timedelta(days=1 if result != "skipped" else 0)).isoformat()
    query(
        "INSERT INTO activity VALUES(?,?,?,?,?,?,?)",
        ticket,
        k,
        bank[k]["revision"],
        result,
        note[:320],
        now(),
        d,
    )


REPORT_STYLE = """
*{box-sizing:border-box}
:root{--ink:#12203a;--soft:#526682;--line:#dce5ef;--blue:#2153d4;--green:#087965}
body{max-width:1010px;margin:0 auto;padding:5vh 5vw;color:var(--ink);background:#f6f9fd;
font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC",sans-serif}
header,li>div,h2{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
header{color:var(--blue);font-weight:670;font-size:16px;letter-spacing:-.03em}
time{color:var(--soft);font-weight:500;font-size:13px;white-space:nowrap;font-variant-numeric:tabular-nums}
h1{font-size:clamp(27px,4.2vw,43px);letter-spacing:-.04em;line-height:1.18;margin:28px 0}
h1 bdi{display:block;font:600 14px/1.7 ui-monospace,monospace;color:var(--blue);letter-spacing:.04em;margin-bottom:5px}
h2{margin:32px 0 12px;justify-content:flex-start;font-size:20px;letter-spacing:-.025em}
h2 strong{font-size:14px;border-radius:100px;padding:1px 10px;background:#e5edff;color:#1343c0}
article{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}
section,ul,.grid{background:white;border:1px solid var(--line);border-radius:16px;box-shadow:0 4px 14px #152c6104}
section{padding:19px;font-weight:540;font-size:14px;color:var(--soft)}
section strong{display:block;font-weight:650;font-size:26px;letter-spacing:-.04em;color:var(--ink);margin:5px 0 12px}
progress{display:block;width:100%;height:7px;appearance:none;border:none;background:#e9eff6;border-radius:8px;overflow:hidden;accent-color:var(--fill,var(--blue))}
progress::-webkit-progress-bar{background:#e9eff6}
progress::-webkit-progress-value{background:var(--fill,var(--blue));border-radius:8px}
progress::-moz-progress-bar{background:var(--fill,var(--blue));border-radius:8px}
section:nth-child(2),table{--fill:var(--green)}section:nth-child(3){--fill:#6682af}
ul{list-style:none;margin:0;padding:0 20px}li{padding:16px 0}li+li,tr+tr{border-top:1px solid var(--line)}
li p{margin:6px 0 0}.grid{padding:0 18px}table{width:100%;border-collapse:collapse}
td{padding:12px 4px}td:first-child{width:26px;font-weight:700;color:#708199}
td.studied{color:var(--green)}td:nth-child(3){white-space:nowrap;text-align:end;padding-inline-end:12px;font-variant-numeric:tabular-nums;font-size:14px}
td:last-child{width:22%}li,td,h1,section{overflow-wrap:anywhere}p{color:var(--soft);margin:8px 0 16px}
footer{color:var(--soft);font-size:13px;margin-block:22px}
@media(max-width:640px){article{grid-template-columns:1fr;gap:10px}section{padding:13px 16px;display:grid;grid-template-columns:1fr auto;align-items:center;gap:7px 12px}section progress{grid-column:1/-1}section strong{margin:0;font-size:19px}.grid{padding-inline:9px}h2{margin-top:24px}body{padding-block:24px}td{font-size:14px}}
"""


def report():
    e = html.escape
    body = []
    for name, n, total in metrics():
        body.append(
            f"<section><span>{e(name)}</span><strong><bdi>{n} / {total}</bdi></strong>"
            f'<progress aria-label="{e(name)}" value="{n}" max="{max(total,1)}"></progress></section>'
        )
    bars = []
    for tid in topics:
        title = lang.title(tid)
        items = [
            k for k, q in regular.items() if q.get("topicId") == tid and q["mode"] in ["topic", "linked"]
        ]
        done = sum(k in latest and latest[k]["outcome"] == "independent" for k in items)
        status_cell = '<td class="studied">✓</td>' if tid in learned else "<td>○</td>"
        bars.append(
            f"<tr>{status_cell}<td>{e(title)}</td><td><bdi>{done} / {len(items)}</bdi></td>"
            f'<td><progress aria-label="{e(title)}" value="{done}" max="{max(1,len(items))}"></progress></td></tr>'
        )
    tasks = []
    for k in review:
        q, result = bank[k], latest[k]
        label = lang.title(q["topicId"]) if q.get("topicId") in topics else q["id"]
        if q.get("locator"):
            label += " · " + q["locator"]
        tasks.append(
            f'<li><div><b>{e(label)}</b><time>{e(tr("due"))} · {e(result["due"])}</time></div>'
            f'<p>{e(tr(result["outcome"]))} · {e(result["note"])}</p></li>'
            if result["note"]
            else f'<li><div><b>{e(label)} · {e(tr(result["outcome"]))}</b><time>{e(tr("due"))} · {e(result["due"])}</time></div></li>'
        )
    queue = f'<ul>{"".join(tasks)}</ul>' if tasks else ""
    page = f"""<!doctype html><html lang="{e(lang.progress if lang.labels else 'en')}" dir="{lang.direction}">
<head><meta charset="utf-8"><link rel="icon" href="data:,"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>H1 · {C} · {e(lang.title())}</title><style>{REPORT_STYLE}</style></head>
<body><header>H1 Potential<time>{today()}</time></header>
<main><h1><bdi>{C}</bdi>{e(lang.title())}</h1><article>{''.join(body)}</article>
<h2>{e(tr('queue'))} <strong>{len(review)}</strong></h2>{queue}
<h2>{e(tr('topics'))}</h2><p>✓ {e(tr('studied'))}　 ·　 {e(tr('hint'))}</p>
<div class="grid"><table aria-label="{e(tr('topics'))}">{''.join(bars)}</table></div></main>
<footer>{e(tr('snapshot'))}</footer></body></html>"""
    f = base / "progress.html"
    f.write_text(page, encoding="utf8")
    show(str(f))


if cmd == "status":
    show(status())
elif cmd == "report":
    report()
elif cmd == "topics":
    for tid in topics:
        title = lang.title(tid)
        ks = [
            k for k, q in regular.items() if q.get("topicId") == tid and q["mode"] in ["topic", "linked"]
        ]
        show(
            f'{"✓" if tid in learned else "○"} {tid}  {title} · {sum(k in latest and latest[k]["outcome"]=="independent" for k in ks)}/{len(ks)}'
        )
elif cmd == "learn":
    need(args.topic in topics and args.basis.strip(), "Give a topic ID and evidence of study")
    query("INSERT OR REPLACE INTO learned VALUES(?,?,?)", args.topic, args.basis[:320], now())
    learned.add(args.topic)
    show(status())
elif cmd == "sources":
    show(
        [
            fields
            for m in materials.values()
            for fields in [{k: m[k] for k in ["id", "label", "kind", "pages", "topic"] if k in m}]
            if matches(fields, args.term)
        ][: args.limit]
    )
elif cmd == "source":
    show(material(args.id))
elif cmd == "attach":
    f = args.path.expanduser().resolve()
    need(
        f.is_file()
        and f.suffix.lower() in [".pdf", ".md", ".txt", ".ipynb", ".rmd", ".pptx", ".docx", ".csv"],
        "Use one teaching document",
    )
    digest = fingerprint(f)
    found = next((i for i, m in materials.items() if m["sha256"] == digest), None)
    i = found or "local-" + digest[:16]
    if not found or materials[found].get("external"):
        query("INSERT OR REPLACE INTO files VALUES(?,?,?,?)", i, args.kind, str(f), digest)
    show(i)
elif cmd == "link":
    need(
        args.topic in topics and args.source in materials and args.locator.strip(),
        "Check topic, source and question locator",
    )
    need(materials[args.source]["kind"] not in ["solution", "admin"], "Use a question source")
    key = hashlib.sha256(json.dumps([args.source, args.locator.strip()]).encode()).hexdigest()[:18]
    query(
        "INSERT OR IGNORE INTO links VALUES(?,?,?,?,?)",
        key,
        args.topic,
        args.source,
        args.locator.strip(),
        args.skill[:240],
    )
    show(key)
elif cmd == "exam":
    mods = analysis.get("modules", [])
    if not mods:
        h = read("history.json", {})
        show(
            {
                "scope": h.get("scope", course["focus"]),
                "topics": [
                    dict(
                        t,
                        title=lang.title(t["id"], lang.explanations),
                        recall=lang.local_data(lang.questions)
                        .get("topics", {})
                        .get(t["id"], {})
                        .get("recall", t["recall"]),
                    )
                    for t in course["topics"]
                ],
                "findings": [x for x in h.get("findings", []) if matches(x, args.term)][: args.limit],
            }
        )
    elif not args.term:
        show(
            {
                "scope": analysis["scope"],
                "analysis": analysis["analysis"].get("pageIntro"),
                "modules": [[m["id"], m["title"]] for m in mods],
            }
        )
    elif args.term == "overview":
        show({k: v for k, v in analysis["analysis"].items() if k != "practiceLinks"})
    else:
        show(
            ([m for m in mods if m["id"] == args.term] or [m for m in mods if matches(m, args.term)])[
                : args.limit
            ]
        )
elif cmd == "past":
    data = read("history.json", {})
    results = []
    for p in data.get("papers", []):
        for item in p["questions"]:
            results.append(dict(paper=p["paperId"], **item))
    results += data.get("findings", [])
    show(
        {
            "scope": data.get(
                "scope",
                "No question-level history bundled. Consult named papers before asserting trends.",
            ),
            "records": [x for x in results if matches(x, args.term)][: args.limit],
        }
    )
elif cmd == "search":
    show(
        [
            {"key": k, "topic": q.get("topicId"), "preview": lang.question(q)["prompt"][:110]}
            for k, q in regular.items()
            if matches(q, args.term) or matches(lang.question(q), args.term)
        ][: args.limit]
    )
elif cmd == "mistakes":
    show(
        [
            dict(
                key=k,
                due=latest[k]["due"],
                note=latest[k]["note"],
                outcome=latest[k]["outcome"],
                result=tr(latest[k]["outcome"]),
            )
            for k in review
        ]
    )
elif cmd == "papers":
    for pid, p in papers.items():
        _, done = paper_check(pid)
        count = one("SELECT count(*) AS n FROM responses WHERE paper=?", pid)["n"]
        scored = one("SELECT count(score) AS n,sum(score) AS points FROM responses WHERE paper=?", pid)
        show(
            f"{pid} · {p['title']} · {count}/{len(p['questionIds'])} {tr('saved')} · {p.get('durationMinutes','?')} {tr('minutes')} · "
            + (
                f"{tr('submitted')} · {tr('graded')} {scored['n']} · {tr('points')} {scored['points'] or 0:g}"
                if done
                else tr("open")
            )
        )
elif cmd == "resume":
    r = getpending()
    if r:
        present(r)
    else:
        show(status())
elif cmd == "next":
    existing = getpending()
    if existing:
        present(existing)
    else:
        pid = args.paper
        num = None
        if pid:
            p, done = paper_check(pid, True)
            need(not done, "Paper submitted. Use review-paper.")
            num = one("SELECT count(*) AS n FROM responses WHERE paper=?", pid)["n"] + 1
            need(num <= len(p["questionIds"]), "All answers saved. Use handin.")
            k = "mock/" + p["questionIds"][num - 1]
        else:
            mode = args.mode
            pool = [
                k
                for k, q in bank.items()
                if (k in regular or (mode == "review" and k in review))
                and (mode in [None, "review"] or q["mode"] == mode)
                and (not args.topic or q.get("topicId") == args.topic)
                and (not args.id or args.id in [k, q["id"]])
            ]
            if mode == "review":
                pool = [k for k in review if k in pool]
            elif args.id:
                need(len(pool) <= 1, "Use the mode and ID to disambiguate")
            else:
                if mode is None:
                    pool = [k for k in pool if bank[k]["mode"] in ["topic", "linked"]]
                pool = (
                    [k for k in due if k in pool]
                    + [k for k in pool if k not in latest]
                    + [k for k in review if k in pool and k not in due]
                )
            need(
                pool,
                "No matching outstanding activity. Try topics, search, sources, or another mode.",
            )
            k = pool[0]
        ticket = secrets.token_hex(8)
        query("INSERT INTO current VALUES(1,?,?,?,?,?)", ticket, k, bank[k]["revision"], pid, num)
        present(getpending())
elif cmd == "defer":
    need(query("DELETE FROM current WHERE ticket=?", args.ticket).rowcount == 1, "Unknown ticket")
    show("Closed without credit. No answer or progress was recorded.")
elif cmd in ["guide", "mark", "save"]:
    r = pending(args.ticket)
    k = r["k"]
    if cmd == "save":
        need(r["paper"], "Use mark for practice.")
        answer = args.response if args.response is not None else sys.stdin.read()
        need(answer.strip(), "Enter an answer or explicitly pass SKIP")
        query("INSERT INTO responses VALUES(?,?,?,?,NULL)", r["paper"], r["num"], k, answer)
        query("DELETE FROM current")
        show("Saved locally. No feedback before hand-in.")
    else:
        need(not r["paper"], "Save all responses and hand in first.")
        if cmd == "guide":
            show(solution(k))
        else:
            record(args.ticket, k, args.outcome, args.note)
            query("DELETE FROM current")
            latest[k] = one("SELECT * FROM activity WHERE ticket=?", args.ticket)
            review = review_queue()
            due = [i for i in review if latest[i]["due"] <= today()]
            show(status())
elif cmd == "handin":
    p, done = paper_check(args.paper)
    need(
        not done
        and one("SELECT count(*) AS n FROM responses WHERE paper=?", args.paper)["n"]
        == len(p["questionIds"]),
        "Already submitted or missing responses",
    )
    query("UPDATE papers SET submitted=? WHERE id=?", now(), args.paper)
    show("Submitted locally. Review and score each saved response.")
elif cmd in ["review-paper", "score"]:
    p, done = paper_check(args.paper)
    need(done, "Hand in first")
    r = one("SELECT * FROM responses WHERE paper=? AND num=?", args.paper, args.number)
    need(r, "Invalid question number")
    top = p["marks"][args.number - 1]
    k = r["k"]
    if cmd == "review-paper":
        show(
            dict(
                question=lang.question(bank[k]),
                response=r["body"],
                points=top,
                score=r["score"],
                guide=solution(k),
            )
        )
    else:
        need(r["score"] is None and 0 <= args.points <= top, "Already scored or score out of range")
        need(r["body"] != "SKIP" or args.points == 0, "Skipped answers cannot receive marks")
        query(
            "UPDATE responses SET score=? WHERE paper=? AND num=?",
            args.points,
            args.paper,
            args.number,
        )
        record(
            "exam/" + args.paper + "/" + str(args.number),
            k,
            "independent" if args.points == top else "miss",
            args.note,
        )
        show("Score saved")
elif cmd == "verify":
    sols = {s["key"]: s for s in rows("solutions.jsonl")}
    need(
        set(sols) == {k for k in bank if not k.startswith("linked/")},
        "Mismatched question and answer keys",
    )
    for k, s in sols.items():
        q = bank[k]
        need(q["courseId"] == C and s["id"] == q["id"] and q.get("prompt"), "Invalid item")
        for ref in q.get("assetRefs", []) + s.get("solutionAssetRefs", []):
            f = (DATA / ref).resolve()
            need(DATA in f.parents and f.is_file(), "Asset missing or outside package")
    for p in papers.values():
        need(
            len(p["marks"]) == len(p["questionIds"])
            and all("mock/" + i in bank for i in p["questionIds"]),
            "Invalid mock mapping",
        )
    for m in analysis.get("modules", []):
        need(
            all("final/" + i in bank for a in m["actions"] for i in a["questionIds"]),
            "Missing exam action link",
        )
    for m in materials:
        material(m)
    for x in read("history.json", {}).get("findings", []):
        need(
            x["materialId"] in materials and (not x.get("topicId") or x["topicId"] in topics),
            "Invalid evidence locator",
        )
    show(
        dict(
            verified=C,
            items=len(sols),
            unique=len({q["id"] for q in bank.values()}),
            papers=len(papers),
            sources=len(materials),
        )
    )
db.commit()
db.close()
