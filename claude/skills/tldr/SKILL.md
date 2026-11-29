---
name: tldr
description: Condense the previous assistant output into a few bullet points of the most important information. Use when the user invokes /tldr, or says "tldr", "too long", "shorter version", "summarize that", "give me the short version" about the last response.
---

# TL;DR

Rewrite the previous output as a short bullet list. This is a re-read aid for someone who skipped the long version, so it must stand on its own.

## Target

The most recent substantive assistant output before this invocation: the last final answer, report, or plan. If that turn was mostly tool calls, summarize what the turn found and did, not the calls themselves.

If arguments were given, apply them:

- A number (`/tldr 3`) caps the bullet count.
- A word or phrase (`/tldr risks`, `/tldr what do I need to do`) narrows the summary to that angle.
- `all` or `session` summarizes the whole conversation so far instead of only the last output.

## Output

- 3 to 6 bullets by default, fewer if the source is thin. One line each.
- Order by importance, not by the order things appeared.
- Lead with the conclusion or outcome: what is true now, what was decided, what changed.
- Then anything the user has to do or decide. Start those bullets with **Action:** or **Decide:**.
- Then warnings: things that failed, were skipped, are unverified, or are risky. Never drop these to save space.
- Keep exact values that matter: file paths, commands, numbers, error text, names.
- Use plain words. If the long version coined a label or abbreviation, say what it means instead.

Leave out: how the answer was reached, background the user already had, restated questions, caveats that change nothing, and any closing offer or follow-up question.

## Rules

- Summarize only what was actually said. Do not add new findings, new advice, or re-run anything.
- Do not call tools. Everything needed is already in the conversation.
- No preamble, no heading, no sign-off. Output the bullets and stop.
- If there is no earlier output to summarize, say so in one line.
