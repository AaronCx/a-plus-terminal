#!/usr/bin/env bash
# a+Terminal: the dependency policy, CI-enforced.
#
# The allowed list is closed: SwiftTerm, Citadel (with what it pulls in),
# and Aaron's own Meshyy and a-plus-vnc (the package PlusRemote), the latter
# with no dependencies at all. All of them are remote and pinned: nothing is
# vendored, and no package manifest lives in this repository. A new
# dependency is a design decision, not a commit, so this gate fails when one
# appears by any of the ways it can arrive:
#   1. a new remote package, direct or transitive: a new identity in the
#      app's Package.resolved;
#   2. a new package in project.yml: any entry under `packages:`, in any
#      form XcodeGen reads (a local package is never written to
#      Package.resolved, and neither is anything before the next resolution),
#      a second `packages:` block, or a `localPackages:` list;
#   3. a package manifest anywhere in this repo, vendored or our own;
#   4. sources that came from elsewhere, copied in: a folder that is named as
#      such folders are (Vendor, External, deps, ...) at any depth, because
#      every file under aPlusTerminal/ is compiled into both app targets; any
#      C, C++ or Objective-C file or built library, of which this repository
#      has none; or a second copy of PlusRemote's sources beside the pinned
#      package (a folder RemoteCore, PlusRFB or PlusARD): two copies drift
#      apart, and the build takes one of them;
#   5. a prebuilt or Carthage framework among a target's dependencies in
#      project.yml, wherever in the entry its key is written.
# It also fails on a second Package.resolved anywhere in the repo, on an app
# lockfile without pins, on a .gitmodules file, and on a project.yml that
# includes another spec file (this gate reads project.yml alone).
#
# And the packages that are allowed stay pinned: each is asked for in
# project.yml with the version key listed below and nothing looser, and the
# lockfile has a pin for each, at the version project.yml names. A lockfile
# that was forgotten would let a build take whatever a tag points at that day,
# with no record of the revision.
#
# What it cannot see: Swift files copied in under a folder name of their own
# choosing. That is for the reviewer.
#
# Usage: scripts/check-deps.sh [root]
# `root` defaults to the repo this script lives in. Bash, git, find and
# python3 only, so it runs right after checkout, before Xcode is selected.
# CI runs it a second time after package resolution, to catch a lockfile
# that resolution rewrote.
#
# When a dependency is removed, delete its line below in the same pull
# request.
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root"

# identity, then location in lower case without a trailing ".git" or "/".
# Location is pinned as well as identity: an identity is only the last part
# of the URL, so a fork under the same name would otherwise pass.
allowed_pins='a-plus-vnc https://github.com/aaroncx/a-plus-vnc
bigint https://github.com/attaswift/bigint
citadel https://github.com/orlandos-nl/citadel
meshyy https://github.com/aaroncx/meshyy
swift-argument-parser https://github.com/apple/swift-argument-parser
swift-asn1 https://github.com/apple/swift-asn1
swift-atomics https://github.com/apple/swift-atomics
swift-collections https://github.com/apple/swift-collections
swift-crypto https://github.com/apple/swift-crypto
swift-log https://github.com/apple/swift-log
swift-nio https://github.com/apple/swift-nio
swift-nio-ssh https://github.com/wellz26/swift-nio-ssh
swift-system https://github.com/apple/swift-system
swiftterm https://github.com/migueldeicaza/swiftterm'

# name, kind (url or path), value: the `packages:` block of project.yml.
allowed_packages='Citadel url https://github.com/orlandos-nl/Citadel.git
SwiftTerm url https://github.com/migueldeicaza/SwiftTerm.git
Meshyy url https://github.com/AaronCx/meshyy.git
PlusRemote url https://github.com/AaronCx/a-plus-vnc.git'

# name, version key: how project.yml asks for each of them. exactVersion for
# what must not move without a commit; Citadel takes patch updates, which the
# lockfile then holds still.
allowed_version_keys='Citadel minorVersion
SwiftTerm exactVersion
Meshyy exactVersion
PlusRemote exactVersion'

app_lockfile='aPlusTerminal.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'

fail=0
failures=0
bad() { echo "FAIL: $1"; fail=1; failures=$((failures + 1)); }
# The same for a known package whose pin is missing or out of date: nothing
# new arrived, so the advice at the end is not about that.
unpinned=0
bad_pin() { bad "$1"; unpinned=$((unpinned + 1)); }
listed() { grep -qxF -- "$1" <<<"$2"; }

# Files of interest: in a git checkout, tracked files plus new ones that are
# not ignored, so a new manifest or lockfile is seen before it is staged;
# every file on disk otherwise (a copy made to test this script).
# -z: git otherwise prints a path inside quotes, with escapes, when it holds
# a quote, a backslash, a control character or a byte that is not ASCII, and
# a manifest in such a folder would match no pattern below.
files() {
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git ls-files -z --cached --others --exclude-standard | tr '\0' '\n'
    else
        find . \( -name .git -o -name .build -o -name .swiftpm -o -name DerivedData \) -prune \
            -o -type f -print | sed 's|^\./||'
    fi
}

# 1. Lockfiles: only the app's own, in the layout this gate reads, with
#    only known pins. The reader exits 3 when the file has no top-level
#    "pins" list: an older layout keeps its pins one level down, where they
#    would otherwise go unread.
lockfile_missing=0
app_pins=''
if [[ ! -f $app_lockfile ]]; then
    lockfile_missing=1
    bad "$app_lockfile is missing: the app has no lockfile. It is a tracked file (\`make clean\` deletes it with the generated project). Restore it with: git checkout -- $app_lockfile"
fi
while IFS= read -r lockfile; do
    [[ -n $lockfile ]] || continue
    [[ $lockfile == "$app_lockfile" ]] \
        || bad "$lockfile: a Package.resolved beside the app's own."
    [[ -f $lockfile ]] || continue
    status=0
    pins=$(python3 -I -c '
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)
pins = data.get("pins") if isinstance(data, dict) else None
if not isinstance(pins, list):
    sys.exit(3)
for pin in pins:
    if not isinstance(pin, dict):
        print("? ?")
        continue
    location = str(pin.get("location", "")).lower().rstrip("/")
    if location.endswith(".git"):
        location = location[:-4]
    state = pin.get("state")
    version = state.get("version") if isinstance(state, dict) else None
    print(str(pin.get("identity", "?")).lower(), location or "?", version or "-")' "$lockfile") || status=$?
    if [[ $status -eq 3 ]]; then
        bad "$lockfile: no top-level \"pins\" list. This gate reads lockfile versions 2 and 3; in any other layout the pins would go unread."
        continue
    elif [[ $status -ne 0 ]]; then
        bad "$lockfile: could not be read as a Package.resolved."
        continue
    fi
    if [[ $lockfile == "$app_lockfile" ]]; then
        app_pins=$pins
        [[ -n $pins ]] || bad "$lockfile: the pins list is empty. The app has remote packages, so its lockfile cannot be."
    fi
    while read -r identity location _; do
        [[ -n $identity ]] || continue
        listed "$identity $location" "$allowed_pins" \
            || bad "$lockfile: pin \"$identity $location\" is not on the allowed list."
    done <<<"$pins"
done < <(files | grep -E '(^|/)Package\.resolved$' || true)

# 2. project.yml: only the known packages, each from its known place. Every
#    key under `packages:` is a package, whatever follows it. One with
#    neither a `url:` nor a `path:` line is printed as "unplaced" (XcodeGen
#    also reads `github: owner/repo`), and one written on a single line as
#    "inline": both fail below. The block's own key may be quoted. Every
#    block under that key is read, and a second one fails as "twice":
#    XcodeGen keeps only one of them. A version key is printed as "asks".
[[ -f project.yml ]] || bad "project.yml is missing."
declared=$(awk '
    function flush() { if (name != "" && !placed) print name, "unplaced", "-"; name = "" }
    /^["\047]?packages["\047]?[[:space:]]*:[[:space:]]*(#.*)?$/ { flush(); inside = 1; blocks++; next }
    inside && /^[^[:space:]#]/ { flush(); inside = 0 }
    !inside { next }
    /^  [^[:space:]#]/ {
        flush()
        name = $0; sub(/^  /, "", name)
        rest = name; sub(/^[^:]*:?[[:space:]]*/, "", rest); sub(/^#.*/, "", rest)
        sub(/[[:space:]]*:.*/, "", name); gsub(/["\047]/, "", name)
        placed = 0
        if (rest != "") { print name, "inline", "-"; placed = 1 }
        next
    }
    /^    (url|path):/ { kind = $1; sub(/:$/, "", kind); print name, kind, $2; placed = 1 }
    /^    (exactVersion|version|minorVersion|majorVersion|from|minVersion|maxVersion|branch|revision):/ {
        key = $1; sub(/:$/, "", key); value = $2; gsub(/["\047]/, "", value); print name, "asks", key, value
    }
    END { flush(); if (blocks > 1) print "packages:", "twice", "-" }
' project.yml 2>/dev/null || true)
[[ -n $declared ]] || bad "project.yml: no packages were read from the packages: block (has its layout changed?)."
while IFS= read -r package; do
    [[ -n $package ]] || continue
    case $package in
        *' unplaced -')
            bad "project.yml: package \"${package% unplaced -}\" has neither a url: nor a path: line. Write one of the two; no other form (github: and the like) is read here." ;;
        *' inline -')
            bad "project.yml: package \"${package% inline -}\" is written on one line. Write it as a block with a url: or a path: line." ;;
        *' twice -')
            bad "project.yml has more than one packages: block. XcodeGen keeps only one of them: write every package in one block." ;;
        *' asks '*) ;; # read below
        *)
            listed "$package" "$allowed_packages" || bad "project.yml: package \"$package\" is not on the allowed list." ;;
    esac
done <<<"$declared"
# Each known package, as project.yml has it now: its version key, and its pin.
while read -r name _ url; do
    listed "$name url $url" "$declared" || continue # missing, or reported above
    key=$(sed -n "s/^$name //p" <<<"$allowed_version_keys")
    asked=$(sed -n "s/^$name asks //p" <<<"$declared")
    version=${asked#"$key "}
    if [[ $asked != "$key "* || $version == *$'\n'* ]]; then
        bad_pin "project.yml: package \"$name\" is asked for with \"$(tr '\n' ' ' <<<"$asked" | sed 's/ *$//')\". Ask for it with $key: and no other version key."
        version=''
    fi
    [[ -n $app_pins ]] || continue # reported above
    location=$(tr '[:upper:]' '[:lower:]' <<<"${url%.git}")
    pinned=$(awk -v location="$location" '$2 == location { print $3 }' <<<"$app_pins")
    if [[ -z $pinned ]]; then
        bad_pin "$app_lockfile: no pin for package \"$name\" ($url). Resolve the packages (xcodebuild -resolvePackageDependencies) and commit the lockfile."
    elif [[ $key == exactVersion && -n $version && $pinned != "$version" ]]; then
        bad_pin "$app_lockfile: package \"$name\" is pinned at $pinned, project.yml asks for $version. Resolve the packages and commit the lockfile."
    fi
done <<<"$allowed_packages"
if [[ -f project.yml ]]; then
    # The key anywhere on a line that is not a comment: first in a list item,
    # on a later line of one, or inside braces.
    prebuilt=$(sed -E 's/(^|[[:space:]])#.*$//' project.yml \
        | grep -nE '(^|[^A-Za-z0-9_])["'\'']?(framework|carthage)["'\'']?[[:space:]]*:' || true)
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        bad "project.yml:$line: a prebuilt framework is a dependency. A target depends on targets, on the packages above and on Apple's SDK only."
    done <<<"$prebuilt"
    if grep -qE '^["'\'']?include["'\'']?[[:space:]]*:' project.yml; then
        bad "project.yml includes another spec file. This gate reads project.yml alone: declare packages and dependencies in it."
    fi
    if grep -qE '^["'\'']?localPackages["'\'']?[[:space:]]*:' project.yml; then
        bad "project.yml has a localPackages: list, which XcodeGen reads as packages. Declare a local package in the packages: block, with a path: line."
    fi
fi

# 3. No package in this repo: whatever a manifest here declared (a remote
#    package, a binary target, a plugin) would arrive past the lists above.
while IFS= read -r manifest; do
    [[ -n $manifest ]] || continue
    bad "$manifest: a package manifest. Every package is remote and pinned; none lives in this repository."
done < <(files | grep -E '(^|/)Package(@swift-[0-9.]+)?\.swift$' || true)

# 4. No other way in: nothing vendored under any folder, no second copy of
#    the remote desktop package, no submodules. In any letter case: this
#    Mac's file system does not tell vendor/ from Vendor/. A tree is printed
#    up to the folder below the one with the name.
[[ ! -e .gitmodules ]] || bad ".gitmodules exists: submodules are not allowed."
while IFS= read -r tree; do
    [[ -n $tree ]] || continue
    bad "$tree/: third-party or package sources inside this repository. Nothing is vendored here."
done < <(files | awk -F/ '{
    path = ""
    for (i = 1; i < NF; i++) {
        path = path (i > 1 ? "/" : "") $i
        if (tolower($i) ~ /^(vendor(ed|s)?|third[-_ ]?party|packages?|extern(al|als)?|deps?|dependencies|lib(s|raries)?|pods|carthage|submodules|royalvnc.*)$/) {
            print path (i + 1 < NF ? "/" $(i + 1) : "")
            next
        }
    }
}' | sort -u)
while IFS= read -r file; do
    [[ -n $file ]] || continue
    bad "$file: a C, C++ or Objective-C file or a built library. This repository is Swift and has none of its own; what needs one comes as a pinned package."
done < <(files | grep -iE '\.(c|cc|cpp|cxx|m|mm|h|hh|hpp|s|asm|a|o|dylib|tbd)$|\.(xc)?framework/' || true)
while IFS= read -r tree; do
    [[ -n $tree ]] || continue
    bad "$tree/: a second copy of a module of PlusRemote. Change it at https://github.com/AaronCx/a-plus-vnc and pin the new version."
done < <(files | sed -nE 's#^((.*/)?(RemoteCore|PlusRFB|PlusARD))/.*#\1#p' | sort -u)

if [[ $fail -eq 0 ]]; then
    echo "OK: dependencies are the allowed list (lockfile pins, project.yml packages and target dependencies; nothing vendored)."
elif [[ $failures -gt $((lockfile_missing + unpinned)) ]]; then
    # Not printed when a missing lockfile or pin is all there is: that is
    # restored or resolved, not agreed.
    echo ""
    echo "A new dependency is a design decision. If this one was agreed, add it to"
    echo "the lists at the top of scripts/check-deps.sh in the same pull request."
fi
exit $fail
