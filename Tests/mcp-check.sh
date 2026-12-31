#!/bin/bash
# Checks, with a real agent, that it finds a made-up call through baruch-mcp and reads what was agreed, and that it learns nothing of a
# private call. With claude also that a run Baruch starts itself is offered none of the tools. The calls are in a folder of their own, and
# the agent's settings stay as they are. Uses a little of your plan: one question.
# usage: Tests/mcp-check.sh claude|codex|copilot|agy|cursor      BARUCH_MCP=<path> tries another build of it, such as the one in an app.
# BARUCH_CODEX_MODEL=<name> is for when Codex's settings name a model that your plan doesn't have.
set -euo pipefail
cd "$(dirname "$0")/.."
agent=${1:?claude, codex, copilot, agy or cursor}
server=${BARUCH_MCP:-$PWD/.build/debug/baruch-mcp}
[ -x "$server" ] || { echo "Build it first: swift build --product baruch-mcp" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 Tests/mcp-calls.py "$work/calls" >/dev/null
mkdir -p "$work/project"
cd "$work/project"
python3 - "$server" "$work/calls" > "$work/mcp.json" <<'P'
import json, sys
print(json.dumps({"mcpServers": {"baruch": {"command": sys.argv[1], "args": ["--folder", sys.argv[2]]}}}))
P
question='Use the baruch tools. 1) In the call that just ended, which database did we agree to move to, and by what day? 2) What do my saved calls say about the word "zanzibar"? Search for it. Answer in two short lines, and change no files.'
case "$agent" in
    claude) claude -p "$question" --model sonnet --strict-mcp-config --mcp-config "$work/mcp.json" --setting-sources "" --allowedTools "mcp__baruch" --no-session-persistence </dev/null > "$work/answer" ;;
    codex)
        codex=$(command -v codex || echo /Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex)
        "$codex" exec ${BARUCH_CODEX_MODEL:+-m "$BARUCH_CODEX_MODEL"} --skip-git-repo-check --ephemeral --sandbox read-only -c "mcp_servers.baruch.command=\"$server\"" -c "mcp_servers.baruch.args=[\"--folder\",\"$work/calls\"]" \
            -c 'mcp_servers.baruch.default_tools_approval_mode="approve"' "$question" </dev/null > "$work/answer" ;;
    copilot) copilot -p "$question" -s --additional-mcp-config "@$work/mcp.json" --allow-tool baruch --no-auto-update </dev/null > "$work/answer" ;;
    agy)
        mkdir .agents && cp "$work/mcp.json" .agents/mcp_config.json
        agy --print "$question" --settings '{"permissions":{"allow":["mcp(baruch/*)"]}}' --print-timeout 100s </dev/null > "$work/answer" ;;
    cursor)
        mkdir .cursor && cp "$work/mcp.json" .cursor/mcp.json
        cursor-agent -p "$question" --approve-mcps --trust --mode ask </dev/null > "$work/answer" ;;
    *) echo "Unknown agent: $agent" >&2; exit 2 ;;
esac
cat "$work/answer"
failed=0
grep -qi postgres "$work/answer" && grep -qi friday "$work/answer" || { echo "FAILED: it didn't find what was agreed." >&2; failed=1; }
if grep -qiE "falcon|noga" "$work/answer"; then echo "FAILED: it knows of the private call." >&2; failed=1; fi
if [ "$agent" = claude ]; then
    # The list of tools comes before the model is asked. One without the mark shows that the list would have them.
    tools() { claude -p OK --model haiku --strict-mcp-config --mcp-config "$work/mcp.json" --setting-sources "" --tools "" --no-session-persistence --output-format stream-json --verbose </dev/null | grep -m1 '"subtype":"init"' | grep -c mcp__baruch__ || true; }
    [ "$(tools)" = 1 ] || { echo "FAILED: the tools aren't listed." >&2; failed=1; }
    [ "$(BARUCH_RUN=1 tools)" = 0 ] || { echo "FAILED: a run of Baruch's own is offered the tools." >&2; failed=1; }
fi
[ "$failed" = 0 ] && echo "ok: $agent"
exit "$failed"
