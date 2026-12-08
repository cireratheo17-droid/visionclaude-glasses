#!/bin/bash
# Start Claude Code with the VisionClaude channel.
# Approval prompts stay on: only VisionClaude's reply tools are pre-approved
# (see session/.claude/settings.local.json, written by ./setup.sh).
set -e
cd "$(dirname "$0")/session" 2>/dev/null || { echo "Run ./setup.sh first."; exit 1; }
exec claude --dangerously-load-development-channels "server:visionclaude" "$@"
