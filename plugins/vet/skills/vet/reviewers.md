# Tested reviewer commands

These commands start a fresh session that can read the project but can't change it. Each was tested in December 2026 by asking the agent to write a file. This is a list of examples, not of what the skill supports.

Run them from the project's root. `<brief>` and `<answer>` are files outside the project.

| Agent | Command |
| --- | --- |
| Antigravity | `agy --settings '{"permissions":{"deny":["write_file(*)","command(*)","mcp(*)"]}}' -p "$(cat <brief>)" > <answer>` |
| Claude Code | `claude -p --restricted --strict-mcp-config --tools Read,Grep,Glob --no-session-persistence < <brief> > <answer>` |
| Codex | `codex exec -s read-only --ephemeral -o <answer> - < <brief>` |
| Copilot | `copilot -s --no-ask-user --model <model> --deny-tool=write --deny-tool=shell -p "$(cat <brief>)" > <answer>` |

- **Antigravity:** `--sandbox` doesn't stop it from writing files when the user's saved settings approve every tool. The deny rules do.
- **Copilot:** it runs models from several vendors, so use it for a vendor nothing else covers. `copilot help config` lists the models, including some the account can't use. Those fail within seconds, so try the vendor's next one.

If a command fails because an option has changed, treat the agent as one that isn't listed here.
