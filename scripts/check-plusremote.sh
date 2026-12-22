#!/usr/bin/env bash
# a+Terminal: who may import and link which remote desktop client,
# CI-enforced.
#
# The Monitor talks to RemoteDesktopBackend, a protocol of RemoteCore. The
# clients behind it are reached from one place each:
#   1. nothing of the third-party VNC client that 1.0.4 shipped (RoyalVNCKit,
#      with its CryptoSwift fork) is left: no Swift file of this repository
#      imports it, and no source of the app or its widget names it;
#   2. exactly one app file imports PlusRFB, our own VNC client: the factory
#      that builds it for every monitor, in both app targets;
#   3. exactly one app file imports PlusARD, our own Apple Screen Sharing
#      client: the beta's switch for Mac monitors. That file is wholly inside
#      `#if MESHYY`: its first line opens the condition, its last line closes
#      it, and nothing between them closes it or leaves it by an `#else`. So
#      the App Store target compiles none of it;
#   4. project.yml links PlusRFB once, in the template both app targets
#      share, and PlusARD once, in the aPlusTerminal (beta) target's own
#      list, never in the template or in aPlusTerminalAppStore. The unit
#      tests compile against both with `link: false`, and nothing else links
#      either. scripts/check-no-meshyy.sh proves the result on the built app.
# RemoteCore, PlusRFB and PlusARD come from the package PlusRemote, which lives at
# https://github.com/AaronCx/a-plus-vnc and holds its own rules there
# (scripts/check-package.sh): no dependencies, the import allow-list, the
# clean-room list, no personal hosts. scripts/check-deps.sh pins it here and
# refuses a second copy of it.
#
# Usage: scripts/check-plusremote.sh [root]
# `root` defaults to the repo this script lives in; a copy made to test this
# script has to be a git checkout too. Bash, git and the standard text tools
# only (grep, sed, awk), so it runs right after checkout. Written for the
# bash 3.2 that macOS ships.
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root"
# Bytes, not characters. In a UTF-8 locale grep passes over a line that holds
# a byte which is not UTF-8, and no rule would see that line.
export LC_ALL=C

# The only app file that imports PlusRFB.
plusrfb_importer="aPlusTerminal/VNC/VNCBackendFactory.swift"
# The only app file that imports PlusARD.
plusard_importer="aPlusTerminal/VNC/VNCMacBackendChoice.swift"
# An import line up to the module's name: at the start of a line or after a
# semicolon, behind a block comment, attributes, an access level, a kind
# (`import class Module.Type`). The same shape the package's own script
# reads.
import_prefix='(^|;)[[:space:]]*(/\*([^*]|\*+[^*/])*\*+/[[:space:]]*)*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?'

fail=0
report() { echo "FAIL: $1"; fail=1; }

# Tracked files plus new ones that are not ignored. -z: git otherwise prints
# a name inside quotes, with escapes, when it holds a quote, a backslash, a
# control character or a byte that is not ASCII. That names no file, and
# every rule would skip it.
all_swift=$(git ls-files -z --cached --others --exclude-standard | tr '\0' '\n' \
    | { grep -E '\.swift$' || true; } \
    | while IFS= read -r f; do if [[ -f "$f" ]]; then echo "$f"; fi; done)
app_swift=$(printf '%s\n' "$all_swift" | grep -E '^(aPlusTerminal|aPlusTerminalWidgets)/' || true)
[[ -n "$app_swift" ]] || report "no Swift file of the app was found, so no import was checked."

# The files of a list with a line that matches, one per line. "?" marks a
# file grep could not read: it is reported, not taken for one with no match.
matching() {  # matching <file list> <extended regex> [extra grep option]
    printf '%s\n' "$1" | while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        status=0
        grep -aqE ${3:+"$3"} -- "$2" "$file" || status=$?
        if [[ $status -eq 0 ]]; then echo "$file"; elif [[ $status -gt 1 ]]; then echo "?$file"; fi
    done
}
importers_of() {  # importers_of <file list> <module>
    matching "$1" "${import_prefix}$2([^A-Za-z0-9_]|\$)"
}
refuse() {  # refuse <files> <what is wrong>
    while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        if [[ "$file" == "?"* ]]; then
            report "${file#?}: grep could not read it, so this rule did not check it."
        else
            report "$file $2"
        fi
    done <<<"$1"
}

# 1.
for module in RoyalVNCKit CryptoSwift; do
    refuse "$(importers_of "$all_swift" "$module")" \
        "imports $module, which this app no longer has: the Monitor talks to RemoteCore's RemoteDesktopBackend."
done
refuse "$(matching "$app_swift" 'royalvnc|cryptoswift' -i)" \
    "names the removed VNC client: the app has one, and names none to a person."

# 2 and 3. Exactly the one file: one importer too many and none at all are
# both wrong (with none, the rules below would pass on a client that is not
# there). Both app targets build into one products folder, so an import of
# PlusARD outside the condition might find the module by accident; rule 3
# does not rely on the compiler for it.
sole_importer() {  # sole_importer <module> <file> <why>
    local found
    found=$(importers_of "$app_swift" "$1")
    refuse "$(printf '%s\n' "$found" | grep -vxF -- "$2" || true)" "imports $1. $3"
    printf '%s\n' "$found" | grep -qxF -- "$2" || report "$2 does not import $1: it is the one app file that does."
}
sole_importer PlusRFB "$plusrfb_importer" \
    "Only $plusrfb_importer may: everything else talks to RemoteCore's RemoteDesktopBackend."
sole_importer PlusARD "$plusard_importer" \
    "Only $plusard_importer may: this client is beta-only, behind its switch."
if [[ -f "$plusard_importer" ]]; then
    # Depth of `#if` blocks line by line: 1 from the first line on, back to 0
    # on the last line only, and never an `#else` or `#elseif` of the outer
    # block, whose code would be compiled without MESHYY. The first return
    # to 0 has to be the last line: after an early `#endif` a second
    # top-level block (`#if !MESHYY`, `#if DEBUG`) would hold its code at
    # depth 1, which the depth alone does not tell from the first block.
    outside=$(awk '
        /^[[:space:]]*#if([[:space:]]|$)/ { depth++; if (NR == 1 && $0 !~ /^#if MESHYY[[:space:]]*$/) print NR": the first line is not #if MESHYY" ; next }
        /^[[:space:]]*#(else|elseif)([[:space:]]|$)/ { if (depth == 1) print NR": an #else of the outer #if MESHYY"; next }
        /^[[:space:]]*#endif([[:space:]]|$)/ { depth--; if (depth == 0) { closed = NR; if (!first_closed) first_closed = NR }; next }
        NR == 1 { print "1: the first line is not #if MESHYY" }
        depth == 0 && NF { print NR": outside #if MESHYY" }
        END {
            if (NR == 0) print "0: the file is empty"
            else if (closed != NR) print NR": the last line does not close #if MESHYY"
            else if (first_closed != NR) print first_closed": #if MESHYY closes here, before the last line"
        }
    ' "$plusard_importer")
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        report "$plusard_importer:$line. The file must be wholly inside #if MESHYY, from its first line to its last."
    done <<<"$outside"
fi

# 4. Every dependency entry of project.yml that names one of the two, read
#    whole: `- package: PlusRemote`, then `product:` and perhaps `link:` on
#    lines of their own. A name written in any other form (inside braces,
#    quoted) is a finding, because it would go unread here.
if [[ -f project.yml ]]; then
    links=$(awk '
        function finish() {
            if (product == "PlusRFB" || product == "PlusARD") {
                place = section " " owner
                if (pkg != "PlusRemote") print product " is taken from package \"" pkg "\", not from PlusRemote"
                else if (place == "targets: aPlusTerminalTests:") {
                    if (link == "false") tests[product]++
                    else print "aPlusTerminalTests links " product ": the unit tests need link: false (its symbols come from the host app)"
                } else if (link != "" && link != "true") print owner " has " product " with link: " link
                else if (product == "PlusRFB" && place == "targetTemplates: aPlusTerminalApp:") linked[product]++
                else if (product == "PlusARD" && place == "targets: aPlusTerminal:") linked[product]++
                else if (product == "PlusARD") print owner " links PlusARD: only the aPlusTerminal (beta) target may, in its own list"
                else print owner " links PlusRFB: only the template both app targets share does"
            }
            product = pkg = link = ""
        }
        { sub(/(^|[[:space:]])#.*/, "") }
        /^[[:space:]]*$/ { next }
        /PlusRFB|PlusARD/ && !/^        product: (PlusRFB|PlusARD)[[:space:]]*$/ { print "line " NR " names a client in a form this gate does not read: " $0 }
        /^[^ ]/ { finish(); section = $1; owner = ""; next }
        /^  [^ ]/ { finish(); owner = $1; next }
        section == "targets:" && /^    templates: \[aPlusTerminalApp\][[:space:]]*$/ { shared[owner]++ }
        /^    [^ ]/ || /^      - / { finish() }
        /^      - package: / { pkg = $3 }
        /^        product: / { product = $2 }
        /^        link: / { link = $2 }
        END {
            finish()
            if (linked["PlusRFB"] != 1) print "PlusRFB is linked " linked["PlusRFB"] + 0 " times in the shared template, expected once"
            if (linked["PlusARD"] != 1) print "PlusARD is linked " linked["PlusARD"] + 0 " times in the aPlusTerminal target, expected once"
            if (tests["PlusRFB"] != 1 || tests["PlusARD"] != 1) print "the unit tests list PlusRFB and PlusARD once each, with link: false"
            if (shared["aPlusTerminal:"] != 1 || shared["aPlusTerminalAppStore:"] != 1) print "aPlusTerminal and aPlusTerminalAppStore no longer both use the template aPlusTerminalApp"
        }
    ' project.yml)
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        report "project.yml: $line."
    done <<<"$links"
else
    report "project.yml is missing."
fi

if [[ $fail -eq 0 ]]; then
    echo "OK: PlusRFB and PlusARD have one importer each and are linked where they belong, and nothing is left of the old VNC client ($(printf '%s\n' "$all_swift" | grep -c . || true) Swift files read)."
fi
exit $fail
