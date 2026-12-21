#!/usr/bin/env bash
# a+Terminal: Packages/PlusRemote stays independent of this app, CI-enforced.
#
# The package is Aaron's own code and will move to its own repository. That
# move is only cheap if the package never learns about the app. The app
# depends on the package; never the reverse. This gate fails when a file
# under Packages/PlusRemote:
#   1. names a compilation condition this app's project.yml defines. Such a
#      condition is never set while the package compiles, so `#if` on it
#      would be silently false in both app targets;
#   2. names the app's module or one of its source folders, in an import or
#      anywhere else;
#   3. names a path outside the package's folder (`../`, or a file or folder
#      of this repository: the names are read from the tree, see rule 3
#      below), or the package holds a symbolic link;
#   4. names an app identifier (bundle id, app group, launch environment);
#   5. contains a string the App Store binary may not contain. The package
#      is compiled once and linked into both app targets, so it cannot have
#      a beta-only part (scripts/check-no-meshyy.sh scans the built app; this
#      catches the same strings in seconds instead of after the build).
# Rules 1 to 4 read every file of the package: sources, tests, the manifest,
# scripts, documents and fixtures. Rule 5 reads its Swift files, which are
# what is compiled.
# It then checks the other direction of the seam:
#   6. Monitor uses only the first-party PlusRFB factory, linked through
#      the shared app template. No legacy adapter, package or selector.
#   7. the Windows invitation UI is wholly inside the beta condition.
# And it runs the package's own rules (Packages/PlusRemote/scripts/check-package.sh),
# which travel with the package when it moves: no dependencies, the import
# allow-list, the README's API list, the clean-room list, no personal hosts.
#
# Bash, git and the standard text tools only (grep, sed, awk, find), so it
# runs right after checkout. Written for the bash 3.2 that macOS ships.
set -euo pipefail
cd "$(dirname "$0")/.."
# Bytes, not characters. In a UTF-8 locale grep passes over a line that holds
# a byte which is not UTF-8, and rules 1 to 4 would not see that line.
export LC_ALL=C

pkg="Packages/PlusRemote"

# The app's modules and source folders all start with this name.
app_name='aPlusTerminal'
# Strings the App Store binary may not contain. Keep in step with
# copy_needles and icase_needles in scripts/check-no-meshyy.sh. The first
# list is matched in any letter case. The second is matched as written: in
# lower case those three are ordinary prose ("is still running").
# PlusRFB is common to both targets. Keep app-only names out of its sources.
store_needles='meshyy|scroll[ -]?trace|scrollgesturetracer|buildchannel|diagnosticuploadrace|vncframetelemetry|vnctelemetry|vnc_telemetry|vnc\.telemetry|monitor telemetry overlay|frame statistics on the monitor screen|vncbackendchoice|monitor vnc backend|royalvnc|cryptoswift|pcviewerscreen|pcviewermodel|pcinvitationfield|pcdisplayscrollview|pcinvitationcontrol'
store_needles_exact='Resuming your session|Still Running|Resume Session|View Windows PC|pc\.invitation'
plusrfb_importer="aPlusTerminal/VNC/VNCBackendFactory.swift"
# An import line up to the module's name: at the start of a line or after a
# semicolon, behind a block comment, attributes, an access level, a kind
# (`import class Module.Type`). The same shape the package's own script
# reads.
import_prefix='(^|;)[[:space:]]*(/\*([^*]|\*+[^*/])*\*+/[[:space:]]*)*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?'

fail=0
report() { echo "FAIL: $1"; fail=1; }

if [[ ! -f "$pkg/Package.swift" ]]; then
    echo "FAIL: $pkg/Package.swift is missing."
    exit 1
fi

# Tracked files plus new ones that are not ignored. -z: git otherwise prints
# a name inside quotes, with escapes, when it holds a quote, a backslash, a
# control character or a byte that is not ASCII. That names no file, and
# every rule would skip it.
repo_files=$(git ls-files -z --cached --others --exclude-standard | tr '\0' '\n' | while IFS= read -r f; do if [[ -f "$f" ]]; then echo "$f"; fi; done)
pkg_files=$(printf '%s\n' "$repo_files" | grep -E "^$pkg/" || true)
pkg_swift=$(printf '%s\n' "$pkg_files" | grep -E '\.swift$' || true)

# "file:line:text" for every line of the listed files that matches. A file
# that is not text (a captured stream) has no lines to match; a Swift file is
# always read as text, because one stray NUL byte in it still compiles. A pattern that
# grep cannot compile and a file that it cannot read are printed as findings
# too: neither may pass as "no match".
hits() {  # hits <file list> <extended regex> [extra grep option]
    local status=0
    printf '' | grep -qE ${3:+"$3"} -- "$2" || status=$?
    if [[ $status -gt 1 ]]; then
        echo "the pattern of this rule is not a valid expression (grep status $status), so the rule checked nothing."
        return 0
    fi
    printf '%s\n' "$1" | while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        status=0
        binary=-I
        [[ "$file" == *.swift ]] && binary=-a
        found=$(grep -nE "$binary" ${3:+"$3"} -- "$2" "$file") || status=$?
        if [[ $status -gt 1 ]]; then
            echo "$file: grep could not read it (status $status), so this rule did not check it."
        elif [[ -n "$found" ]]; then
            printf '%s\n' "$found" | while IFS= read -r line; do echo "$file:$line"; done
        fi
    done
}
fail_on() {  # fail_on <what is wrong> <hits>
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        report "$line"
        echo "      $1"
    done <<<"$2"
}

# 1. The app's compilation conditions, read from project.yml: every literal
#    word in a SWIFT_ACTIVE_COMPILATION_CONDITIONS value, X for every
#    X_CONDITION build setting (a condition that is only ever passed on the
#    xcodebuild command line appears nowhere else), and NAME for every
#    -DNAME in an OTHER_SWIFT_FLAGS value, written on the setting's own line
#    or as a list under it.
literal=$(grep -E '^[[:space:]]*SWIFT_ACTIVE_COMPILATION_CONDITIONS:' project.yml \
    | sed -E 's/^[^:]*:[[:space:]]*//; s/"//g; s/\$\([^)]*\)//g' | tr ' ' '\n' | grep -E '^[A-Z][A-Z0-9_]*$' || true)
switches=$(grep -oE '^[[:space:]]*[A-Z][A-Z0-9_]*_CONDITION:' project.yml | sed -E 's/^[[:space:]]*//; s/_CONDITION:$//' || true)
defines=$(awk '
    function indent(text) { match(text, /^[[:space:]]*/); return RLENGTH }
    /^[[:space:]]*#/ { next }
    inside && NF && (indent($0) < depth || (indent($0) == depth && $0 !~ /^[[:space:]]*-([[:space:]]|$)/)) { inside = 0 }
    /^[[:space:]]*["\047]?OTHER_SWIFT_FLAGS[^:]*:/ { inside = 1; depth = indent($0) }
    inside {
        line = $0
        while (match(line, /-D[[:space:]]*[A-Za-z_][A-Za-z0-9_]*/)) {
            name = substr(line, RSTART, RLENGTH); sub(/^-D[[:space:]]*/, "", name); print name
            line = substr(line, RSTART + RLENGTH)
        }
    }
' project.yml)
conditions=$(printf '%s\n%s\n%s\n' "$literal" "$switches" "$defines" | { grep -v '^$' || true; } | LC_ALL=C sort -u | tr '\n' '|' | sed 's/|$//')
if [[ -z "$conditions" ]]; then
    report "no compilation condition could be read from project.yml, so rule 1 would pass without checking anything."
else
    fail_on "The package may not name a compilation condition of this app ($(printf '%s' "$conditions" | tr '|' ' ')): it is never defined while the package compiles." \
        "$(hits "$pkg_files" "(^|[^A-Za-z0-9_])($conditions)(_CONDITION)?([^A-Za-z0-9_]|\$)")"
fi

# 2. The app's module and folders.
fail_on "The package may not name the app's module or its folders, in an import or anywhere else." \
    "$(hits "$pkg_files" "(^|[^A-Za-z0-9_])$app_name")"

# 3. Paths outside the folder, and symbolic links. Besides `../`, the names
#    are read from the tree, so a new file, folder or script of this
#    repository is covered without an edit here:
#      - a tracked file or folder at the top of this repository that the
#        package does not have at its own top. A plain folder name counts
#        with a slash after it (Resources/); a file name, and a folder name
#        with a dot in it (.github), wherever it starts a path;
#      - in a folder both have at the top (docs/, scripts/), every entry of
#        this repository's folder that the package's folder lacks (docs/qa,
#        scripts/check-deps.sh);
#      - a folder that lies beside the package in the folder holding it.
#    Not covered: a file both have at the top (README.md, LICENSE and the
#    like cannot be told apart by name), and a mention with no path in it,
#    such as the name of a make target.
#    The hand-over notes and the local notes file are never committed, so
#    the tree does not hold them: they are named below.
# Puts a backslash before every character that means something in an
# extended regular expression, so that a name is matched as it is written.
ere() { sed 's/[][\\.^$*+?(){}|]/\\&/g'; }
# The entries one level below a folder, a folder with a trailing slash.
entries() {  # entries <file list> <folder with a trailing slash, or "" for the top>
    printf '%s\n' "$1" | awk -v prefix="$2" 'prefix == "" || index($0, prefix) == 1 {
        rest = substr($0, length(prefix) + 1)
        cut = index(rest, "/")
        if (rest != "") print (cut ? substr(rest, 1, cut) : rest)
    }' | LC_ALL=C sort -u
}
# One alternative per line, as one expression.
alternatives() { printf '%s' "$1" | { grep -v '^$' || true; } | ere | tr '\n' '|' | sed 's/|$//'; }

tracked_top=$(entries "$(git ls-files -z --cached | tr '\0' '\n')" "")
pkg_top=$(entries "$pkg_files" "$pkg/")
holder=${pkg%/*}
plain_folders=""
path_starts=""
inner_paths=""
while IFS= read -r entry; do
    [[ -z "$entry" ]] && continue
    name=${entry%/}
    case "$name" in "$app_name"*) continue ;; esac  # rule 2 reports these
    if [[ "$entry" == "$holder/" ]]; then
        # The folder that holds the package is outside it too.
        plain_folders="$plain_folders$holder"$'\n'
        while IFS= read -r beside; do
            [[ -z "$beside" || "$beside" == "${pkg##*/}/" ]] && continue
            inner_paths="$inner_paths$holder/${beside%/}"$'\n'
        done <<<"$(entries "$repo_files" "$holder/")"
    elif grep -qxF -- "$entry" <<<"$pkg_top"; then
        [[ "$entry" == */ ]] || continue
        own=$(entries "$pkg_files" "$pkg/$entry")
        while IFS= read -r inner; do
            [[ -z "$inner" ]] && continue
            grep -qxF -- "$inner" <<<"$own" || inner_paths="$inner_paths$entry${inner%/}"$'\n'
        done <<<"$(entries "$repo_files" "$entry")"
    elif [[ "$entry" == */ && "$name" != *.* ]]; then
        plain_folders="$plain_folders$name"$'\n'
    else
        path_starts="$path_starts$name"$'\n'
    fi
done <<<"$tracked_top"

outside='\.\./|(^|[^A-Za-z0-9_])Vendor/|project\.yml|HANDOFF-|CLAUDE\.local'
names=$(alternatives "$plain_folders")
[[ -z "$names" ]] || outside="$outside|(^|[^A-Za-z0-9_./-])($names)/"
names=$(alternatives "$path_starts")
[[ -z "$names" ]] || outside="$outside|(^|[^A-Za-z0-9_./-])($names)([^A-Za-z0-9_-]|\$)"
names=$(alternatives "$inner_paths")
[[ -z "$names" ]] || outside="$outside|(^|[^A-Za-z0-9_-])($names)([^A-Za-z0-9_-]|\$)"
fail_on "The package may not name a path outside its own folder." \
    "$(hits "$pkg_files" "$outside")"
while IFS= read -r link; do
    [[ -z "$link" ]] && continue
    report "$link is a symbolic link: the package may not point outside its folder."
done <<<"$(find "$pkg" -type l -not -path '*/.build/*' -not -path '*/.swiftpm/*' 2>/dev/null || true)"

# 4. App identifiers.
fail_on "The package may not name an app identifier." \
    "$(hits "$pkg_files" 'APLUSTERMINAL_|com\.aaroncx\.|group\.com\.')"

# 5. Strings the App Store binary may not contain.
fail_on "This string fails the App Store binary check, and the package is linked into the App Store target." \
    "$(hits "$pkg_swift" "$store_needles" -i)"
fail_on "This string fails the App Store binary check, and the package is linked into the App Store target." \
    "$(hits "$pkg_swift" "$store_needles_exact")"

# 6. The first-party factory is the app's sole PlusRFB importer. Reject
#    stale vendor references, the old switch, and accidental imports in
#    widgets even when both schemes share a build products folder.
app_swift=$(printf '%s\n' "$repo_files" | grep -E '^(aPlusTerminal|aPlusTerminalWidgets)/.*\.swift$' || true)
fail_on "Remove the old VNC backend, selector or fork from the app." \
    "$(hits "$app_swift" 'royalvnc|cryptoswift|vncbackendchoice' -i)"
rfb_importers=$(printf '%s\n' "$app_swift" | while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    status=0
    grep -aqE "${import_prefix}PlusRFB([^A-Za-z0-9_]|\$)" "$file" || status=$?
    if [[ $status -eq 0 ]]; then echo "$file"; elif [[ $status -gt 1 ]]; then echo "?$file"; fi
done)
if [[ "$rfb_importers" != "$plusrfb_importer" ]]; then
    report "Expected exactly $plusrfb_importer to import PlusRFB. Found: ${rfb_importers:-none}."
fi
# Read complete dependency entries. Both app targets inherit the linked
# product from the template. Only the unit tests may use link: false.
if ! awk '
    function finish() {
        if (product == "PlusRFB") {
            if (pkg != "PlusRemote") bad=1
            if (section == "targetTemplates:" && owner == "aPlusTerminalApp:" &&
                (link == "" || link == "true")) shared++
            else if (section == "targets:" && owner == "aPlusTerminalTests:" && link == "false") tests++
            else bad=1
        }
        product=pkg=link=""
    }
    { sub(/[[:space:]]*#.*/, "") }
    /^[[:space:]]*$/ { next }
    # Require the project file to use normal block form for this product.
    /PlusRFB/ && !/^        product: PlusRFB$/ { bad=1 }
    /^[^ ]/ { finish(); section=$1; owner=""; next }
    /^  [^ ]/ { finish(); owner=$1; next }
    section == "targets:" && /^    templates: \[aPlusTerminalApp\]$/ {
        if (owner == "aPlusTerminal:") beta++
        if (owner == "aPlusTerminalAppStore:") store++
    }
    /^    [^ ]/ || /^      - / { finish() }
    /^      - package: / { pkg=$3 }
    /^        product: / { product=$2 }
    /^        link: / { link=$2 }
    END {
        finish()
        exit !(!bad && shared == 1 && tests == 1 && beta == 1 && store == 1)
    }
' project.yml; then
    report "Link PlusRFB once in the shared app template and use link: false only in unit tests."
fi

# 7. Keep the invitation UI beta-only. The source gate covers the whole
#    file, including any outer else branch. The built-app gate checks
#    the menu, user-facing copy, and compiled UI types independently.
for basename in PCInvitationField PCViewerScreen PCDisplay PCViewerModel; do
    pc_source="aPlusTerminal/VNC/$basename.swift"
    if [[ ! -f "$pc_source" ]]; then
        report "$pc_source is missing."
        continue
    fi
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
            if (NR == 0) print "empty source"
            else if (closed != NR) print NR": the last line does not close #if MESHYY"
            else if (first_closed != NR) print first_closed": #if MESHYY closes here, before the last line"
        }
    ' "$pc_source")
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        report "$pc_source:$line. The file must be wholly inside #if MESHYY, from its first line to its last."
    done <<<"$outside"
done

# The package's own rules.
if [[ -x "$pkg/scripts/check-package.sh" ]]; then
    "$pkg/scripts/check-package.sh" || fail=1
else
    report "$pkg/scripts/check-package.sh is missing or not executable."
fi

if [[ $fail -eq 0 ]]; then
    echo "OK: Packages/PlusRemote names nothing of the app ($(printf '%s\n' "$pkg_files" | grep -c . || true) files, $(printf '%s\n' "$pkg_swift" | grep -c . || true) of them Swift; conditions checked: $(printf '%s' "$conditions" | tr '|' ' '))."
fi
exit $fail
