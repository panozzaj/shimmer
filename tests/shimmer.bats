#!/usr/bin/env bats

# Tests for shimmer
#
# SAFETY: All tests use mock binaries (echo-based). No real commands are ever
# invoked. The mock binary just prints "PASSTHROUGH <args>" to confirm it ran.

setup() {
  # Create a temp directory for each test
  TEST_DIR="$(mktemp -d)"

  # Set up a fake shims directory mirroring real structure
  SHIMS_DIR="$TEST_DIR/shims"
  mkdir -p "$SHIMS_DIR/rules"

  # Copy the real shimmer script
  PROJECT_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  cp "$PROJECT_DIR/bin/shimmer" "$SHIMS_DIR/shimmer"
  chmod +x "$SHIMS_DIR/shimmer"

  # Create a mock binary that just echoes its args
  MOCK_BIN_DIR="$TEST_DIR/mock-bin"
  mkdir -p "$MOCK_BIN_DIR"
  cat > "$MOCK_BIN_DIR/heroku" <<'MOCK'
#!/bin/bash
echo "PASSTHROUGH $*"
MOCK
  chmod +x "$MOCK_BIN_DIR/heroku"

  cat > "$MOCK_BIN_DIR/kubectl" <<'MOCK'
#!/bin/bash
echo "PASSTHROUGH $*"
MOCK
  chmod +x "$MOCK_BIN_DIR/kubectl"

  cat > "$MOCK_BIN_DIR/fly" <<'MOCK'
#!/bin/bash
echo "PASSTHROUGH $*"
MOCK
  chmod +x "$MOCK_BIN_DIR/fly"

  # PATH: shims first, then mock binaries, then system PATH for utilities.
  # The mock binaries shadow any real heroku/fly/kubectl on the system.
  export PATH="$SHIMS_DIR:$MOCK_BIN_DIR:$PATH"

  # Unset CLAUDECODE by default (tests set it explicitly when needed)
  unset CLAUDECODE
}

teardown() {
  rm -rf "$TEST_DIR"
}

# --- Helper to create a symlink for a command ---

create_shim() {
  local cmd="$1"
  if [[ ! -f "$MOCK_BIN_DIR/$cmd" ]]; then
    echo "FATAL: no mock binary for '$cmd' in $MOCK_BIN_DIR — refusing to run (would hit real binary)" >&2
    return 1
  fi
  ln -sf shimmer "$SHIMS_DIR/$cmd"
}

# --- Helper to create rules ---

create_rules() {
  local cmd="$1"
  local json="$2"
  echo "$json" > "$SHIMS_DIR/rules/$cmd.json"
}

# =============================================================================
# Passthrough tests (no CLAUDECODE)
# =============================================================================

@test "passthrough: heroku command runs normally without CLAUDECODE" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  run "$SHIMS_DIR/heroku" config:set FOO=bar
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH config:set FOO=bar"* ]]
}

@test "passthrough: all args are forwarded" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  run "$SHIMS_DIR/heroku" ps -a myapp --json
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH ps -a myapp --json"* ]]
}

# =============================================================================
# Allowlist mode
# =============================================================================

@test "allowlist: allows listed subcommand" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps", "status"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" ps -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "allowlist: blocks unlisted subcommand" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" config:set FOO=bar
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
  [[ "$output" == *"config:set"* ]]
}

@test "allowlist: blocks push" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" push
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "allowlist: allows bare command (no subcommand, e.g. heroku --help)" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "allowlist: allows bare command with no args" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

# =============================================================================
# Denylist mode
# =============================================================================

@test "denylist: allows unlisted subcommand" {
  create_shim kubectl
  create_rules kubectl '{"mode": "denylist", "commands": ["delete", "drain", "apply"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/kubectl" get pods
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "denylist: blocks listed subcommand" {
  create_shim kubectl
  create_rules kubectl '{"mode": "denylist", "commands": ["delete", "drain", "apply"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/kubectl" delete deployment nginx
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
  [[ "$output" == *"delete"* ]]
}

@test "denylist: blocks apply" {
  create_shim kubectl
  create_rules kubectl '{"mode": "denylist", "commands": ["delete", "drain", "apply"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/kubectl" apply -f manifest.yaml
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

# =============================================================================
# Subcommand extraction (flag skipping)
# =============================================================================

@test "subcommand extraction: skips -a flag with value" {
  create_shim heroku
  create_rules heroku '{
    "mode": "allowlist",
    "commands": ["ps"],
    "flag_args": ["-a", "--app"]
  }'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" -a myapp ps
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "subcommand extraction: skips --app flag with value" {
  create_shim heroku
  create_rules heroku '{
    "mode": "allowlist",
    "commands": ["ps"],
    "flag_args": ["-a", "--app"]
  }'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" --app myapp ps
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "subcommand extraction: skips --app=value form" {
  create_shim heroku
  create_rules heroku '{
    "mode": "allowlist",
    "commands": ["ps"],
    "flag_args": ["-a", "--app"]
  }'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" --app=myapp ps
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "subcommand extraction: skips boolean flags" {
  create_shim heroku
  create_rules heroku '{
    "mode": "allowlist",
    "commands": ["ps"],
    "flag_args": ["-a", "--app"]
  }'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" --json ps -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

# =============================================================================
# Colon-style subcommands (heroku pg:info, etc.)
# =============================================================================

@test "colon subcommands: allows pg:info" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["pg:info", "pg:locks", "ps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" pg:info -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "colon subcommands: blocks pg:reset" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["pg:info", "pg:locks", "ps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" pg:reset -a myapp
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

# =============================================================================
# Error messages
# =============================================================================

@test "block message includes the subcommand" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" maintenance:on
  [ "$status" -eq 1 ]
  [[ "$output" == *"maintenance:on"* ]]
}

@test "block message includes help hint" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" push
  [ "$status" -eq 1 ]
  [[ "$output" == *"shimmer allowed"* ]]
  [[ "$output" == *"human"* ]]
}

@test "custom block_message is used" {
  create_shim heroku
  create_rules heroku '{
    "mode": "allowlist",
    "commands": ["ps"],
    "block_message": "NOPE: heroku {cmd} is forbidden here"
  }'

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" push
  [ "$status" -eq 1 ]
  [[ "$output" == *"NOPE: heroku push is forbidden here"* ]]
}

# =============================================================================
# No rules file = block everything (safe default)
# =============================================================================

@test "no rules file: blocks everything in Claude mode" {
  create_shim heroku
  # Don't create any rules file

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" ps
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "no rules file: passthrough without CLAUDECODE" {
  create_shim heroku
  # Don't create any rules file

  run "$SHIMS_DIR/heroku" ps
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

# =============================================================================
# Explicit binary path in rules
# =============================================================================

@test "explicit binary: uses configured path" {
  create_shim heroku
  create_rules heroku "{
    \"mode\": \"allowlist\",
    \"commands\": [\"ps\"],
    \"binary\": \"$MOCK_BIN_DIR/heroku\"
  }"

  CLAUDECODE=1 run "$SHIMS_DIR/heroku" ps
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

# =============================================================================
# CLI management: shimmer test
# =============================================================================

@test "cli: test reports ALLOWED for permitted command" {
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps"]}'

  run "$SHIMS_DIR/shimmer" test heroku ps
  [ "$status" -eq 0 ]
  [[ "$output" == *"ALLOWED"* ]]
}

@test "cli: test reports BLOCKED for forbidden command" {
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps"]}'

  run "$SHIMS_DIR/shimmer" test heroku push
  [ "$status" -eq 0 ]
  [[ "$output" == *"BLOCKED"* ]]
}

# =============================================================================
# CLI management: shimmer allowed
# =============================================================================

@test "cli: allowed lists commands" {
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps", "status"]}'

  run "$SHIMS_DIR/shimmer" allowed heroku
  [ "$status" -eq 0 ]
  [[ "$output" == *"apps"* ]]
  [[ "$output" == *"ps"* ]]
  [[ "$output" == *"status"* ]]
}

# =============================================================================
# CLI management: shimmer list
# =============================================================================

@test "cli: list shows managed commands" {
  create_rules heroku '{"mode": "allowlist", "commands": ["ps", "apps"]}'
  create_rules kubectl '{"mode": "denylist", "commands": ["delete"]}'

  run "$SHIMS_DIR/shimmer" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"heroku"* ]]
  [[ "$output" == *"allowlist"* ]]
  [[ "$output" == *"kubectl"* ]]
  [[ "$output" == *"denylist"* ]]
}

# =============================================================================
# CLI management: shimmer add / remove
# =============================================================================

@test "cli: add creates rules and symlink" {
  run "$SHIMS_DIR/shimmer" add mytool --mode denylist --commands "destroy,nuke"
  [ "$status" -eq 0 ]

  # Rules file exists
  [ -f "$SHIMS_DIR/rules/mytool.json" ]

  # Symlink exists
  [ -L "$SHIMS_DIR/mytool" ]

  # Rules content is correct
  run jq -r '.mode' "$SHIMS_DIR/rules/mytool.json"
  [ "$output" = "denylist" ]

  run jq -r '.commands[0]' "$SHIMS_DIR/rules/mytool.json"
  [ "$output" = "destroy" ]
}

@test "cli: remove deletes rules and symlink" {
  # Set up
  "$SHIMS_DIR/shimmer" add mytool --mode allowlist --commands "list"

  # Remove
  run "$SHIMS_DIR/shimmer" remove mytool
  [ "$status" -eq 0 ]
  [ ! -f "$SHIMS_DIR/rules/mytool.json" ]
  [ ! -L "$SHIMS_DIR/mytool" ]
}

# =============================================================================
# Subprocess simulation (the key use case)
# =============================================================================

@test "subprocess: script calling heroku is blocked under CLAUDECODE" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  # Create a script that shells out to heroku
  cat > "$TEST_DIR/deploy.sh" <<'SCRIPT'
#!/bin/bash
heroku maintenance:on -a myapp 2>&1
SCRIPT
  chmod +x "$TEST_DIR/deploy.sh"

  # Run with CLAUDECODE — the subprocess should be blocked
  # Script's exit code is the heroku call's exit code (1 = blocked)
  CLAUDECODE=1 run "$TEST_DIR/deploy.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
  [[ "$output" == *"maintenance:on"* ]]
}

@test "subprocess: script calling heroku works without CLAUDECODE" {
  create_shim heroku
  create_rules heroku '{"mode": "allowlist", "commands": ["ps"]}'

  cat > "$TEST_DIR/deploy.sh" <<'SCRIPT'
#!/bin/bash
heroku maintenance:on -a myapp
SCRIPT
  chmod +x "$TEST_DIR/deploy.sh"

  # Without CLAUDECODE — passthrough
  run "$TEST_DIR/deploy.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

# =============================================================================
# Multi-level subcommand matching (space-separated, e.g. fly-style)
# =============================================================================

# The gate now extracts all positional args and tries progressively shorter
# prefixes against the allowlist/denylist. "machine list" matches before "machine".

@test "multi-level: allows specific two-word subcommand" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["machine list", "machine status"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" machine list -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: blocks unlisted two-word subcommand in same group" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["machine list", "machine status"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" machine destroy abc123
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "multi-level: whole-group allowlist still works" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["status", "platform"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" platform regions
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: longest match wins over shorter match" {
  # "secrets" is allowed broadly, but "secrets set" is not in the list.
  # With longest-match-first, "secrets set" tries "secrets set" (no match),
  # then falls back to "secrets" (match) → allowed.
  # This is the "whole group allowed" case.
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["secrets"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" secrets set FOO=bar
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: specific two-word entry without broad group blocks other subcommands" {
  # Only "secrets list" is allowed, not "secrets" broadly
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["secrets list"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" secrets set FOO=bar
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "multi-level: bare group command blocked when only subcommands are listed" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["machine list", "machine status"]}'

  # "fly machine" with no subcommand — "machine" is not in the list, only "machine list" etc.
  CLAUDECODE=1 run "$SHIMS_DIR/fly" machine
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "multi-level: denylist blocks specific two-word subcommand" {
  create_shim fly
  create_rules fly '{"mode": "denylist", "commands": ["machine destroy", "machine kill"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" machine destroy abc123
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "multi-level: denylist allows unlisted two-word subcommand" {
  create_shim fly
  create_rules fly '{"mode": "denylist", "commands": ["machine destroy", "machine kill"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" machine list -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: flags between positional args are skipped" {
  create_shim fly
  create_rules fly '{
    "mode": "allowlist",
    "commands": ["machine list"],
    "flag_args": ["-a", "--app"]
  }'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" machine -a myapp list
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: three-word subcommand matches" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["volumes snapshots list"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" volumes snapshots list -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: three-word blocks when only two-word is listed" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["volumes snapshots list"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" volumes snapshots restore snap123
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

@test "multi-level: colon-style still works alongside space-style" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["pg:info", "machine list"]}'

  CLAUDECODE=1 run "$SHIMS_DIR/fly" pg:info -a myapp
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: passthrough when not in Claude Code" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["machine list"]}'

  run "$SHIMS_DIR/fly" machine destroy abc123
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSTHROUGH"* ]]
}

@test "multi-level: subprocess blocked for two-word subcommand" {
  create_shim fly
  create_rules fly '{"mode": "allowlist", "commands": ["machine list"]}'

  cat > "$TEST_DIR/cleanup.sh" <<'SCRIPT'
#!/bin/bash
fly machine destroy abc123 2>&1
SCRIPT
  chmod +x "$TEST_DIR/cleanup.sh"

  CLAUDECODE=1 run "$TEST_DIR/cleanup.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOCKED"* ]]
}

# =============================================================================
# Help
# =============================================================================

@test "cli: help shows usage" {
  run "$SHIMS_DIR/shimmer" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gatekeeper"* ]]
  [[ "$output" == *"install"* ]]
  [[ "$output" == *"add"* ]]
}
