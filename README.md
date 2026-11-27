# agent-configs

This repository holds personal settings for agentic command-line tools, with one folder for each tool. Today it holds the settings for Claude Code, in `claude/`.

## Set up Claude Code on a new machine

1. Install Claude Code with the native installer, and install `jq` and `tmux`.
2. Clone this repository.
3. Run `bash claude/sync.sh install`.
4. Do what the script lists under "Left to do by hand", then restart Claude Code.

The install copies the files in `claude/home/` into `~/.claude`. It deletes nothing. When it replaces a file, it first saves the old one beside it with a `.bak-` ending.

The install replaces `settings.json` as a whole. On a machine where work plugins are already switched on, switch them on again after the install, because the stored settings do not list them.

## Save a change made on this machine

1. Run `bash claude/sync.sh export`.
2. Read the changes with `git diff`, then commit and push.

## Know what travels

- **Travels:** `settings.json`, the global `CLAUDE.md`, the hook scripts, the teammate launcher, the status line script, and the output style.
- **Stays behind:** Skills, agents, plugins, MCP servers, sessions, and history. Set those up again on each machine.
- **Never stored:** Keys. Copy the Bedrock key file to `~/.claude/secrets/` by hand. The export stops when a file looks like a key.
- **Removed at export:** Work-internal plugins and AWS account numbers. The list of what to remove is at the top of `claude/sync.sh`.

## Add another tool

Give the tool its own folder beside `claude/`, with its own copy of the files and its own script.
