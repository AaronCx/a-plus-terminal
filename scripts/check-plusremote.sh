#!/usr/bin/env bash
# a+Terminal: who may import which VNC client, CI-enforced.
#
# The Monitor talks to RemoteDesktopBackend, a protocol of RemoteCore. The
# clients behind it are reached from one place each:
#   1. only the files listed below import RoyalVNCKit: the RoyalVNC backend
#      and its Quality preset. The list may only shrink.
#   2. only the beta switch imports PlusRFB or PlusARD, and that file is
#      wholly inside `#if MESHYY`: its first line opens the condition, its
#      last line closes it, and nothing between them closes it or leaves it by
#      an `#else`. So the App Store target compiles none of it.
# RemoteCore, PlusRFB and PlusARD come from the package PlusRemote, which lives at
# https://github.com/AaronCx/a-plus-vnc and holds its own rules there
# (scripts/check-package.sh): no dependencies, the import allow-list, the
# clean-room list, no personal hosts. scripts/check-deps.sh pins it here.
#
# Bash, git and the standard text tools only (grep, sed, awk), so it runs
# right after checkout. Written for the bash 3.2 that macOS ships.
set -euo pipefail
cd "$(dirname "$0")/.."
# Bytes, not characters. In a UTF-8 locale grep passes over a line that holds
# a byte which is not UTF-8, and no rule would see that line.
export LC_ALL=C

# The only app files that may import RoyalVNCKit. A ceiling: delete a line
# in the commit that removes that file's import, never add one.
kit_importers="aPlusTerminal/VNC/RoyalVNCConnectionAdapter.swift
aPlusTerminal/VNC/VNCQualityPreset.swift"
# The only app file that may import PlusRFB or PlusARD: the beta-only switch
# between RoyalVNC and our own clients.
plusrfb_importer="aPlusTerminal/VNC/VNCBackendChoice.swift"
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
app_swift=$(git ls-files -z --cached --others --exclude-standard | tr '\0' '\n' \
    | { grep -E '^(aPlusTerminal|aPlusTerminalWidgets)/.*\.swift$' || true; } \
    | while IFS= read -r f; do if [[ -f "$f" ]]; then echo "$f"; fi; done)
[[ -n "$app_swift" ]] || report "no Swift file of the app was found, so no import was checked."

# The app files that import a module, one per line. "?" marks a file grep
# could not read: it is reported, not taken for a file with no import.
importers_of() {  # importers_of <module>
    printf '%s\n' "$app_swift" | while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        status=0
        grep -aqE "${import_prefix}$1([^A-Za-z0-9_]|\$)" "$file" || status=$?
        if [[ $status -eq 0 ]]; then echo "$file"; elif [[ $status -gt 1 ]]; then echo "?$file"; fi
    done
}
only() {  # only <module> <allowed files> <why>
    while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        if [[ "$file" == "?"* ]]; then
            report "${file#?}: grep could not read it, so its imports were not checked."
            continue
        fi
        printf '%s\n' "$2" | grep -qxF -- "$file" || report "$file imports $1. $3"
    done <<<"$(importers_of "$1")"
}

# 1.
only RoyalVNCKit "$kit_importers" \
    "Only the RoyalVNC backend's own files may: everything else talks to RemoteCore's RemoteDesktopBackend."

# 2. Both app targets build into one products folder, so an import outside
#    the condition might find the module by accident; this rule does not rely
#    on the compiler for it.
for module in PlusRFB PlusARD; do
    only "$module" "$plusrfb_importer" \
        "Only $plusrfb_importer may: our own clients are beta-only, behind their switch."
done
if [[ -f "$plusrfb_importer" ]]; then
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
            if (closed != NR) print NR": the last line does not close #if MESHYY"
            else if (first_closed != NR) print first_closed": #if MESHYY closes here, before the last line"
        }
    ' "$plusrfb_importer")
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        report "$plusrfb_importer:$line. The file must be wholly inside #if MESHYY, from its first line to its last."
    done <<<"$outside"
fi

if [[ $fail -eq 0 ]]; then
    echo "OK: RoyalVNCKit, PlusRFB and PlusARD have no other importer ($(printf '%s\n' "$app_swift" | grep -c . || true) files read)."
fi
exit $fail
