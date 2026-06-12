# shimmer

PATH-based shims that let AI coding agents (Claude Code, etc.) safely use CLI tools like `heroku` and `fly`.

## The problem

AI agents run shell commands. Some CLI tools have a mix of safe read-only commands (`heroku ps`, `fly status`) and dangerous ones (`heroku maintenance:on`, `fly deploy`). You want the agent to use the safe ones for investigation without risking the dangerous ones.

### Alternatives

**L1: Block the tool entirely.** Add `heroku` to Claude Code's deny list. Simple, but the agent can't run *any* heroku commands -- you have to run them manually and paste the output back.

**L2: Claude Code's built-in allow/deny.** Configure per-subcommand rules in Claude Code settings. This only checks the top-level command Claude invokes directly. If Claude runs `ruby deploy.rb` and that script calls `heroku push`, the deny list never sees it. Also fragile with flag ordering (`-a app` before vs after the subcommand).

**L3: shimmer (this project).** A wrapper binary that sits in your PATH. When `CLAUDECODE=1` is set (inherited by all child processes), it checks subcommands against configurable rules. When the env var is absent, it passes through transparently. This catches commands from scripts, Makefiles, and anything else the agent spawns -- not just direct invocations.

## How it works

```
~/.shimmer/
  shimmer          # the gatekeeper script
  heroku -> shimmer  # symlink
  fly -> shimmer     # symlink
  rules/
    heroku.json    # allowlist/denylist for heroku subcommands
    fly.json       # allowlist/denylist for fly subcommands
```

1. **You** run `heroku push` -- no `CLAUDECODE` env var, shimmer passes through transparently. Zero impact.
2. **Claude Code** runs `heroku push` -- `CLAUDECODE=1` is set, shimmer checks rules, blocks it.
3. **Claude Code** runs `ruby deploy.rb` which calls `heroku push` -- child process inherits `CLAUDECODE=1`, shimmer intercepts, blocks it.

## Install

```bash
git clone <this-repo>
cd shimmer
./install.sh          # copies files to ~/.shimmer
./install.sh --link   # or symlink back to repo (edits take effect immediately)
```

Add to **both** shell config files so shimmer is first in PATH everywhere:

```bash
# ~/.zshenv — needed for non-interactive shells (e.g. Claude Code's bash tool)
export PATH="$HOME/.shimmer:${PATH//$HOME\/.shimmer:/}"

# ~/.zshrc (at the very end) — re-prepend after macOS path_helper reorders PATH
export PATH="$HOME/.shimmer:${PATH//$HOME\/.shimmer:/}"
```

Verify with `shimmer doctor`.

The installer copies example rules for `heroku` and `fly`. Edit `~/.shimmer/rules/*.json` to customize.

When a tool is reachable under more than one name (e.g. `fly` and `flyctl` are the same binary), shim both names and symlink one rules file to the other so the allowlists can't drift: `ln -s fly.json ~/.shimmer/rules/flyctl.json` (the `examples/` directory does the same).

## Usage

```bash
# Add a new command
shimmer add kubectl --mode denylist --commands "delete,drain,apply"

# Test what would happen
shimmer test heroku push        # → BLOCKED
shimmer test heroku ps          # → ALLOWED

# See what's allowed
shimmer allowed heroku

# List managed commands
shimmer list

# Remove a command
shimmer remove kubectl
```

## Rules format

```json
{
  "mode": "allowlist",
  "commands": ["ps", "apps", "pg:info", "machine list"],
  "flag_args": ["-a", "--app"],
  "block_message": "BLOCKED: '{tool} {cmd}' is not allowed in agent sessions."
}
```

- **allowlist** (default): only listed commands are permitted
- **denylist**: all commands are permitted except listed ones
- **Multi-level subcommands**: `"machine list"` matches `fly machine list` but not `fly machine destroy`
- **flag_args**: flags that take a value, so the subcommand extractor skips them correctly

## Requirements

- bash
- [jq](https://jqlang.github.io/jq/) (`brew install jq`)
