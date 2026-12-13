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
#   3. names a path outside the package's folder (`../`, Vendor/,
#      project.yml, one of this repository's own scripts), or the package
#      holds a symbolic link;
#   4. names an app identifier (bundle id, app group, launch environment);
#   5. contains a string the App Store binary may not contain. The package
#      is compiled once and linked into both app targets, so it cannot have
#      a beta-only part (scripts/check-no-meshyy.sh scans the built app; this
#      catches the same strings in seconds instead of after the build).
# Rules 1 to 4 read every file of the package: sources, tests, the manifest,
# scripts, documents and fixtures. Rule 5 reads its Swift files, which are
# what is compiled.
# It then checks the other direction of the seam:
#   6. in the app, only the files listed below import RoyalVNCKit: the
#      RoyalVNC backend and its Quality preset. Everything else talks to
#      RemoteCore's RemoteDesktopBackend. The list may only shrink.
# And it runs the package's own rules (Packages/PlusRemote/scripts/check-package.sh),
# which travel with the package when it moves: no dependencies, the import
# allow-list, the README's API list, the clean-room list, no personal hosts.
#
# Bash, git, grep and find only, so it runs right after checkout. Written
# for the bash 3.2 that macOS ships.
set -euo pipefail
cd "$(dirname "$0")/.."

pkg="Packages/PlusRemote"

# The app's modules and source folders all start with this name.
app_name='aPlusTerminal'
# Any-case strings the App Store binary may not contain. Keep in step with
# copy_needles and icase_needles in scripts/check-no-meshyy.sh.
store_needles='meshyy|scroll ?trace|scrollgesturetracer|buildchannel|diagnosticuploadrace|vncframetelemetry|vnctelemetry|vnc_telemetry|vnc\.telemetry|monitor telemetry overlay|frame statistics on the monitor screen'
# The only app files that may import RoyalVNCKit. A ceiling: delete a line
# in the commit that removes that file's import, never add one.
kit_importers="aPlusTerminal/VNC/RoyalVNCConnectionAdapter.swift
aPlusTerminal/VNC/VNCFramebufferRenderer.swift
aPlusTerminal/VNC/VNCMonitorSession.swift
aPlusTerminal/VNC/VNCQualityPreset.swift"
# An import line up to the module's name: attributes, an access level, a
# kind (`import class Module.Type`). The same shape the package's own script
# reads.
import_prefix='^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?'

fail=0
report() { echo "FAIL: $1"; fail=1; }

if [[ ! -f "$pkg/Package.swift" ]]; then
    echo "FAIL: $pkg/Package.swift is missing."
    exit 1
fi

# Tracked files plus new ones that are not ignored.
repo_files=$(git ls-files --cached --others --exclude-standard | while IFS= read -r f; do if [[ -f "$f" ]]; then echo "$f"; fi; done)
pkg_files=$(printf '%s\n' "$repo_files" | grep -E "^$pkg/" || true)
pkg_swift=$(printf '%s\n' "$pkg_files" | grep -E '\.swift$' || true)

# "file:line:text" for every line of the listed files that matches. A file
# that is not text (a captured stream) has no lines to match.
hits() {  # hits <file list> <extended regex> [extra grep option]
    printf '%s\n' "$1" | while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        { grep -nIE ${3:+"$3"} -- "$2" "$file" || true; } | sed "s|^|$file:|"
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
#    word in a SWIFT_ACTIVE_COMPILATION_CONDITIONS value, and X for every
#    X_CONDITION build setting (a condition that is only ever passed on the
#    xcodebuild command line appears nowhere else).
literal=$(grep -E '^[[:space:]]*SWIFT_ACTIVE_COMPILATION_CONDITIONS:' project.yml \
    | sed -E 's/^[^:]*:[[:space:]]*//; s/"//g; s/\$\([^)]*\)//g' | tr ' ' '\n' | grep -E '^[A-Z][A-Z0-9_]*$' || true)
switches=$(grep -oE '^[[:space:]]*[A-Z][A-Z0-9_]*_CONDITION:' project.yml | sed -E 's/^[[:space:]]*//; s/_CONDITION:$//' || true)
conditions=$(printf '%s\n%s\n' "$literal" "$switches" | grep -v '^$' | LC_ALL=C sort -u | tr '\n' '|' | sed 's/|$//')
if [[ -z "$conditions" ]]; then
    report "no compilation condition could be read from project.yml, so rule 1 would pass without checking anything."
else
    fail_on "The package may not name a compilation condition of this app ($(printf '%s' "$conditions" | tr '|' ' ')): it is never defined while the package compiles." \
        "$(hits "$pkg_files" "(^|[^A-Za-z0-9_])($conditions)(_CONDITION)?([^A-Za-z0-9_]|\$)")"
fi

# 2. The app's module and folders.
fail_on "The package may not name the app's module or its folders, in an import or anywhere else." \
    "$(hits "$pkg_files" "(^|[^A-Za-z0-9_])$app_name")"

# 3. Paths outside the folder, and symbolic links. This repository's own
#    scripts are read from the tree, so a new one is covered without an edit
#    here; the package's scripts/ folder has its own names.
app_scripts=$(printf '%s\n' "$repo_files" | sed -n 's|^scripts/\([^/]*\).*|\1|p' | LC_ALL=C sort -u \
    | sed 's/[.+]/\\&/g' | tr '\n' '|' | sed 's/|$//')
outside='\.\./|(^|[^A-Za-z0-9_])Vendor/|project\.yml'
if [[ -n "$app_scripts" ]]; then
    outside="$outside|(^|[^A-Za-z0-9_-])scripts/($app_scripts)([^A-Za-z0-9_-]|\$)"
fi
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

# 6. The app reaches RoyalVNCKit only through its adapter.
importers=$(printf '%s\n' "$repo_files" | grep -E '^(aPlusTerminal|aPlusTerminalWidgets)/.*\.swift$' | while IFS= read -r file; do
    grep -lE "${import_prefix}RoyalVNCKit([^A-Za-z0-9_]|\$)" "$file" || true
done)
while IFS= read -r file; do
    [[ -z "$file" ]] && continue
    printf '%s\n' "$kit_importers" | grep -qxF -- "$file" \
        || report "$file imports RoyalVNCKit. Only the RoyalVNC backend's own files may: everything else talks to RemoteCore's RemoteDesktopBackend."
done <<<"$importers"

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
