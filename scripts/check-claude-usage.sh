#!/usr/bin/env bash
# a+Terminal: the two texts the usage chip needs on a host, run for real.
#
# Resources/ClaudeUsageSnippet.sh sits in the person's own status line script,
# and Resources/ClaudeUsageLook.txt runs on their host, so both are checked in
# real shells and a real tmux, together with the app's own reader. No
# simulator, no network, nothing outside temporary folders.
# Needs python3, tmux and a Swift compiler. A missing one fails the check:
# without tmux nothing would show that the right pane is read.
set -euo pipefail
cd "$(dirname "$0")/.."

snippet=Resources/ClaudeUsageSnippet.sh
look=Resources/ClaudeUsageLook.txt

# The README shows the same lines the app copies.
python3 -I - "$snippet" README.md <<'PY'
import sys
snippet, readme = (open(path, encoding="utf-8").read() for path in sys.argv[1:])
if "```sh\n" + snippet + "```\n" not in readme:
    sys.exit("FAIL: README.md does not show Resources/ClaudeUsageSnippet.sh as it is")
print("ok    README.md shows the snippet the app copies")
PY

# The look also goes through processes and tmux clients. Every text that says
# what the app reads has to say so.
for text in README.md Resources/PrivacyPolicy.md docs/privacy/index.md aPlusTerminal/Servers/ClaudeUsageSetupView.swift; do
    grep -q "running processes and tmux clients" "$text" ||
        { echo "FAIL: $text does not say that the look goes through processes and tmux clients"; exit 1; }
done
# And the answer holds the figures of every running Claude Code, not only of
# the one on screen.
for text in README.md Resources/PrivacyPolicy.md docs/privacy/index.md docs/app-store/privacy-questionnaire.md \
    aPlusTerminal/Servers/ClaudeUsageSetupView.swift; do
    grep -q "up to 24, also those in other terminals" "$text" ||
        { echo "FAIL: $text does not say that the figures of all running Claude Codes come back"; exit 1; }
done
[ "$(grep '^\*\*Claude Code usage\*\*' Resources/PrivacyPolicy.md)" = "$(grep '^\*\*Claude Code usage\*\*' docs/privacy/index.md)" ] ||
    { echo "FAIL: the two privacy policies differ on Claude Code usage"; exit 1; }
echo "ok    the texts name everything the look goes through and brings back"

python3 -I scripts/claude-usage/snippet_test.py "$snippet"

build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
swiftc -swift-version 5 -parse-as-library -o "$build/resolve" \
    aPlusTerminal/Terminal/ClaudeUsageHost.swift aPlusTerminal/Terminal/ClaudeUsageSample.swift \
    scripts/claude-usage/resolve.swift
python3 -I scripts/claude-usage/look_test.py "$snippet" "$look" "$build/resolve"
