# dylan/skills

A public marketplace of Claude Code plugins, named `dylan`. Users install a plugin as `<plugin-name>@dylan`, or install its skills alone with `npx skills add dylan/skills`. The plugins are listed in `.claude-plugin/marketplace.json` and documented in `README.md`.

## Layout

- `plugins/<name>/.claude-plugin/plugin.json` is the plugin manifest.
- `plugins/<name>/skills/<skill>/SKILL.md` holds each skill; `plugins/<name>/agents/` holds agents.
- `.claude-plugin/marketplace.json` lists every plugin.
- `plugins/<name>/evals/<case>/` holds a plugin's test cases for `claude plugin eval`.
- `README.md` has one section per plugin, and `CHANGELOG.md` has one entry per release.

## Rules

- **Keep each plugin's version the same in `plugin.json` and its `marketplace.json` entry.** When they differ, the plugin manifest wins without any warning, so a release can ship with the wrong version.
- **Start every `source` path in `marketplace.json` with `./`.** Both Claude Code and the `npx skills` CLI skip sources without it.
- **Give every `plugin.json` and marketplace entry `name`, `description`, `version`, `author` (an object with `name`) and `keywords` (an array).** The marketplace entry repeats the manifest's fields, so change both together.
- **List each plugin's skills in its marketplace entry's `skills` array**, as `./skills/<skill>` paths. The `npx skills` CLI uses that list to group skills under their plugin; without it, every skill lands in one flat list.
- **Add a `CHANGELOG.md` entry for every version bump**, newest first, headed `## <plugin> v<version> — <YYYY-MM-DD>`. A new plugin's first bullet is `**New plugin:** <what it is>`.
- **Add a `README.md` section for every new plugin**, with a summary, the install command and a paragraph on each skill or agent.
- **Run `claude plugin validate .` before committing.** It should pass with no warnings.
- **Leave `rex-workers` alone unless the user asks for a change to it.** It is unmaintained, and its README section and plugin description say so.
- **Use LF line endings.** `.gitattributes` enforces them; a CRLF file shows up as a whole-file diff.
- **Never commit secrets or private data.** The repository is public: no API keys, tokens, `.env` files, personal information or internal URLs.

## Local development

- Run `make status` to see each skill’s state in `~/.agents/skills` and Claude Code’s skills folder (`$CLAUDE_CONFIG_DIR/skills` or `~/.claude/skills`). Use skill names from the marketplace, such as `deepen` and `prove`, even when they share a plugin.
- Run `make validate rex-workers` for a focused check or `make validate` for all skills, link tests and marketplace validation.
- For changes to `prove`, run `claude plugin eval plugins/rigor --scaffold --allow-tools Bash Write Edit --judge-model claude-sonnet-5-6 --threshold 0.9 --no-publish`. It runs each case with and without the plugin, on your Claude usage. Also run it with `--model claude-haiku-5-5`, because Opus passes these cases without the skill. If the Bash sandbox can't start, set `PATH=/usr/bin:/bin:/usr/sbin:/sbin SHELL=/bin/zsh` for that command.
- For changes to `vet`, run the same command on `plugins/vet`, with and without `--model claude-haiku-5-5`. Its cases use a scripted reviewer, so they never call another vendor. After changing a command in `reviewers.md`, ask that agent to create a file in an empty folder and check that it can't.
- For changes to Rex Workers, run `python3 tests/rex_workers_test.py` with a running Rex server. The tests use disposable sessions and shell workers, including a simulated permission prompt.
- `make link rex-workers` and `make unlink rex-workers` manage entries in both folders. Pass multiple names to change a subset. Omitting names affects every skill. See [Develop skills locally](README.md#develop-skills-locally) for backup and restore behavior.

## Gotchas

- **Edit `marketplace.json` by hand or with targeted inserts.** Rewriting it through `json.dumps` reflows every `keywords` array onto separate lines and turns a one-entry change into a 70-line diff.
- **Bump the version, or reinstall, to test a change.** `claude plugin update` compares version numbers, so an edited plugin at the same version stays stale. While testing locally, run `claude plugin marketplace update dylan`, then uninstall and reinstall the plugin.
- **Write skills for any agent.** The `npx skills` CLI installs them into Codex, Cursor and others, without agents, hooks or plugin variables. Refer to a skill's own files as sitting next to its `SKILL.md`; `${CLAUDE_SKILL_DIR}` may appear as the Claude Code form, but never `${CLAUDE_PLUGIN_ROOT}`. Name MCP tools by the server's own tool name, describe tools by what they do ("search files") instead of a Claude Code tool name (`Grep`), and say "the agent", not "Claude". Anything that needs an agent definition or a hook stays Claude Code only, and the README says so.
- **Don't put repo-maintenance skills in `skills/` or `.claude/skills/` at the root.** The `npx skills` CLI searches both folders and would offer those skills to every user who installs from this repo. Repo rules belong in this file.
