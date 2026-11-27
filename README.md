# agent-configs

This repository holds personal settings for agentic command-line tools, with one folder for each tool: Claude Code in `claude/`, and Antigravity (`agy`) in `gemini/`.

## Set up Claude Code on a new machine

1. Install Claude Code with the native installer, and install `jq` and `tmux`.
2. Clone this repository.
3. Run `bash claude/sync.sh install`.
4. Do what the script lists under "Left to do by hand", then restart Claude Code.

The install copies the files in `claude/home/` into `~/.claude`. It deletes nothing. When it replaces a file, it first saves the old one beside it with a `.bak-` ending.

The install replaces `settings.json` as a whole. On a machine where work plugins are already switched on, switch them on again after the install, because the stored settings do not list them.

## Set up Antigravity on a new machine

1. Install Antigravity CLI (`agy`).
2. Clone this repository.
3. Run `bash gemini/sync.sh install`.
4. Install your plugins (for example `agy plugin install ./antigravity` from `pave`), then start a new `agy` session.

The install copies `gemini/config/AGENTS.md` into `~/.gemini/config/`. It deletes nothing. When it replaces a file, it first saves the old one beside it with a `.bak-` ending.

## Save a change made on this machine

1. Run `bash claude/sync.sh export` (Claude Code) or `bash gemini/sync.sh export` (Antigravity).
2. Read the changes with `git diff`, then commit and push.

## Know what travels

- **Claude Code travels:** `settings.json`, the global `CLAUDE.md`, the hook scripts, the teammate launcher, the status line script, and the output style.
- **Antigravity travels:** the global `AGENTS.md` under `~/.gemini/config/`.
- **Stays behind:** Skills, agents, plugins, MCP servers, Antigravity CLI `settings.json`, sessions, and history. Set those up again on each machine.
- **Never stored:** Keys. Copy the Bedrock key file to `~/.claude/secrets/` by hand. The export stops when a file looks like a key.
- **Removed at export:** Work-internal plugins and AWS account numbers. The list of what to remove is at the top of `claude/sync.sh`.

## Add another tool

Give the tool its own folder beside `claude/`, with its own copy of the files and its own script.
