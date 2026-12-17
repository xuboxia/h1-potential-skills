# H1 Potential · Agent Skills

[Choose a subject](https://h1potential.com/) · [中文下载页](https://h1potential.com/?lang=zh) · [Codex Pencil](https://github.com/xuboxia/codex-pencil) · [H1 Code Pad](tools/h1-code-pad/) · [MIT](LICENSE)

Choose a subject. Start with one question. Come back to the same place next time.

This starter project contains 11 independent skills, 136 short recall tasks, an offline study log and a local document index. Each folder under `skills/` works on its own. The helper requires Python 3.9+ with SQLite and uses only the standard library. The host agent teaches, reads documents and checks answers. No H1 account or API key is needed by the helper.

## Install one subject

Run from this folder in a terminal. Inspect the path first if desired.

```sh
python3 install.py FNCE30001 --check
python3 install.py FNCE30001
```

This copies one folder to `$CODEX_HOME/skills` or `~/.codex/skills`. For another agent that supports SKILL.md and running local Python, use `--destination PATH` pointing to its skills directory. Existing folders are left alone. Open a fresh agent session and invoke the skill by name.

> $h1-fnce30001 Show my progress, then quiz me on CAPM. Let me answer before giving feedback.

> $h1-swen20003 用英文出一道 Java 题，等我作答，再用中文讲解并记下错因。

The agent should supply any example needed for a recall task. A course document is only needed for document-specific practice. These self-checks are coaching prompts. They do not predict an exam.

## A first session

Try the course example with `$h1-fnce30001`. Your agent asks about the required return on a stock. If you use the market return where the risk premium belongs, your agent can flag that first mistake and put the topic back into review. Studying the explanation and solving a fresh problem independently count separately.

```text
FNCE30001  Investments
Learning · topics studied   █░░░░░░░░░░░  1/11  9%
Revision · independent      ░░░░░░░░░░░░  0/11  0%
Attempted · unique items    █░░░░░░░░░░░  1/11  9%
Review queue 1 · Due 0
```

For handwriting on a Mac and an iPad, the optional [Codex Pencil](https://github.com/xuboxia/codex-pencil) tool can send a page to your chosen Codex chat. Nothing is sent by the study helper.

## 中文快速开始

在[网站](https://h1potential.com/?lang=zh)选科并下载，解压后打开 `START-HERE.html`。从完整源码安装投资学，可以在仓库根目录运行 `python3 install.py FNCE30001`。已有同名安装不会被覆盖。

> $h1-fnce30001 用英文出题，中文讲解和显示进度。先从上次未完成的题继续，没有记录就从课程示例开始。等我作答后再解释。

下次可以直接说「复习上次做错的题，给我更新后的进度页」。学习记录保存在本机，和网站旧进度相互独立。公开版每个专题有一道回忆练习。需要具体课件或历年卷时，请使用自己有权使用的文件，并先了解所选 Agent 对文件的处理方式。

## Language preferences

The skill follows the learner’s conversation until they set a preference. A copied exam or a snippet of code does not change it. Learners can change the whole session or choose different languages for progress, exercises and explanations. Ask in everyday language.

> 以后进度条和讲解用中文，题目保留原文。

> For this session only, use Spanish for the progress report and explanation.

A saved preference applies to the same local profile across courses. It is stored separately from the study records. A language switch keeps question IDs, attempts, scores and unfinished papers. Existing learner text is preserved.

From a skill folder, inspect the active settings with `python3 scripts/study.py language`. The examples below show an ongoing mixed-language setting, a temporary report, and a reset to automatic selection.

```sh
python3 scripts/study.py language zh-Hans --questions original
python3 scripts/study.py --progress-lang es report
python3 scripts/study.py language auto
```

The agent passes a conversation language using `--lang TAG`. Without that signal the stand-alone CLI uses a saved preference, then `H1_LANG`, system locale and finally English. The 18 built-in progress label sets cover English, Simplified and Traditional Chinese, Japanese, Korean, Spanish, French, German, Italian, Portuguese, Arabic, Hindi, Vietnamese, Indonesian, Malay, Thai, Turkish and Russian. English, both Chinese scripts, Japanese, Korean and Spanish include translated topic maps and recall prompts. The agent handles additional languages in conversation. To localize a missing report catalog, use `language --template`, translate its values and apply the local JSON with `language --catalog PATH`. The helper uses no translation service.

## Practice with your own material

Give the agent a local class file you are allowed to use. Ask it to index specific questions and cite the PDF page and question number. The helper stores a path and digest without copying the source into this repository. A changed file needs checking before use. Open the corresponding folder to try the commands directly.

```sh
cd skills/h1-fnce30001
python3 scripts/study.py topics
python3 scripts/study.py next --topic W7
python3 scripts/study.py resume
python3 scripts/study.py report
```

To use your own worksheet, run `attach tutorial PATH`, then `link W7 MATERIAL_ID "PDF p. 3 Q2"` with the returned ID. Use these as arguments to the same script. While an item is pending, the next request resumes it. To change topics, finish it or use `defer TICKET`. For a new learner or practice run put `--profile NAME` before the command.

## How progress works

- Learning counts topics explicitly studied. Opening a document does not complete a topic.
- Revision counts distinct items whose latest result was independent. The prompt alone never earns credit.
- Assisted and missed attempts go into review for the next day. They can be retried immediately. A new attempt receives a new ticket, and repeated submission of the previous ticket is rejected.
- The progress page is a snapshot. Run `report` again after practice. No website records are read or synchronised.

On macOS the default storage root is `~/Library/Application Support/h1-potential`. Other systems use `~/.local/share/h1-potential`. Override with `H1_HOME` outside the skill directory. The subfolders identify the profile, course and edition. The SQLite file and report may contain private information. Keep them out of source control. The helper makes no network calls. A hosted agent has its own data handling and may receive information it reads during a session.

## Course map

| Subject | Course | Topics | Invoke |
|---|---|---:|---|
| FNCE10002 | Principles of Finance | 11 | `$h1-fnce10002` |
| FNCE20005 | Corporate Financial Decision Making | 10 | `$h1-fnce20005` |
| FNCE30001 | Investments | 11 | `$h1-fnce30001` |
| FNCE30007 | Derivative Securities | 10 | `$h1-fnce30007` |
| ECON10003 | Introductory Macroeconomics | 13 | `$h1-econ10003` |
| ECON20005 | Competition and Strategy | 11 | `$h1-econ20005` |
| MGMT20005 | Business Decision Analysis | 11 | `$h1-mgmt20005` |
| COMP20008 | Elements of Data Processing | 18 | `$h1-comp20008` |
| SWEN20003 | Object-Oriented Software Development | 7 | `$h1-swen20003` |
| MAST20006 | Probability for Statistics | 27 | `$h1-mast20006` |
| MAST20035 | Operations Research | 7 | `$h1-mast20035` |

## Development

`python3 -m unittest discover tests -v` checks all subject packages, isolated installation, review order, duplicate attempts, changed document detection and progress reporting. For a single package use `python3 skills/h1-fnce30001/scripts/study.py verify`. Keep each skill portable. The shared Python runtime and language settings module are identical in all folders. Update it with `python3 sync_runtime.py` after editing the canonical copies in `skills/h1-fnce10002/scripts/`.

The MIT license covers this starter project's code and original study prompts. Private H1 question banks, mock solutions, teaching files, official papers, marks and learner data are excluded. This independent project does not represent or claim endorsement from any university.
