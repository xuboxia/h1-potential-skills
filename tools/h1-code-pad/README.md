# H1 Code Pad · 编程答题板

[在网页上试写](https://h1potential.com/?lang=zh#codepad) · [Download the Mac skill](https://h1potential.com/subject-skills/h1-code-pad-v1.0.0.zip)

把题目留在对话里，在旁边的小窗写答案。回车换行，**⌘ Return** 提交。小窗不会运行代码。支持 Java、Python、R、SQL、JavaScript、C、C++、Swift 和纯文本。

需要 macOS 14 或更新版本，以及带 Swift 的 Apple 命令行工具。先解压 ZIP，然后按你用的助手选择一种方法。

- **Codex 桌面版**　让 Codex 打开解压后的 `h1-code-pad` 文件夹，运行 `bash scripts/pad.sh open`。小窗里选出题的对话，核对标题和编号。需要时点「打开对话」再确认。
- **Claude Code**　将 `h1-code-pad` 放在 `~/.claude/skills/` 下。在同一台 Mac 的目标对话输入 `/h1-code-pad`，在小窗里选 Claude Code，核对会话编号末 8 位。每次等一份答案，最多 8 分钟。下次交答案时再输入这个命令。

选好对话再写。Tab 和 Shift-Tab 调整缩进，切换对话会切换草稿。点提交时，只发此刻的完整草稿。后续改动要再提交。遇到超时先查原对话。不要粘贴密码、令牌或私有项目代码。

## English

Keep the question open. Type your solution in a floating Mac window and press **Command-Return** to send it to the chat you chose. Return by itself adds a line. Use Tab and Shift-Tab to indent or outdent a selection. The language menu controls highlighting and indentation.

The ZIP contains Swift source and a local build script for macOS 14 or later. Install Apple's command line tools if Swift is missing, then unzip the folder.

1. **Codex desktop**. From the extracted folder run `bash scripts/pad.sh open`, or ask Codex to run it. You can install this as a [Codex skill](https://developers.openai.com/codex/skills) in `~/.agents/skills/h1-code-pad/`. Choose the local chat, check its title and ID suffix, and review the target with **Open chat**.
2. **Local Claude Code**. Place the folder in [your personal skills directory](https://code.claude.com/docs/en/skills) at `~/.claude/skills/h1-code-pad/`. In the chat with the question, type `/h1-code-pad`. In the panel choose Claude Code and match the last eight characters of the session ID. Each command accepts one submission and waits up to eight minutes. Run it again to submit another answer. Hosted Claude chats cannot receive this local handoff.

The browser editor at [H1 Potential](https://h1potential.com/#codepad) also works without the Mac app. Copy your answer there, then paste into the conversation yourself.

## Drafts and delivery

The Mac app saves a separate draft for each host and chat in `~/Library/Application Support/H1 Code Pad/`. It does not read from the handwriting app or run student code. Only explicit submission sends text. Once sent, the selected assistant handles that text under its own settings. Keep secrets out of answers.

Codex uses the desktop app's bundled CLI, local chat list and experimental queue interface. A receipt confirms queueing, not grading. Claude Code uses a temporary, session-specific plain text file. After reading it, the skill removes the confirmed copy. If the session stops or permission is denied, the transfer may remain in the local Claude Code folder. Check the chat before retrying an uncertain submission.

## Build and test

Run from this folder. The installation creates `~/Applications/H1 Code Pad.app`. To update the app, save and quit first, then run the install command again.

```sh
bash scripts/pad.sh check
bash tests/run.sh
bash scripts/pad.sh install
```

The tests use temporary folders, a local simulated Codex transport, and separate simulated Claude Code receivers. They do not sign in, run an AI model, or submit to any real conversation. The panel draws on H1's Java practice window and the conversation picker used by [Codex Pencil](https://github.com/xuboxia/codex-pencil). It is an independent H1 Potential project, distributed under the [MIT licence](LICENSE).
