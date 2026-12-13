#!/usr/bin/env bash
# a+Terminal: the dependency policy, CI-enforced.
#
# The allowed list is closed: SwiftTerm, Citadel (with what it pulls in),
# Aaron's own Meshyy, the vendored RoyalVNCKit with its CryptoSwift fork
# (both go when our own VNC client replaces them), and Aaron's own in-repo
# package Packages/PlusRemote, which has no dependencies at all. A new
# dependency is a design decision, not a commit, so this gate fails when one
# appears by any of the ways it can arrive:
#   1. a new remote package, direct or transitive: a new identity in the
#      app's Package.resolved;
#   2. a new package in project.yml: any entry under `packages:`, in any
#      form XcodeGen reads (a local package is never written to
#      Package.resolved, and neither is anything before the next resolution),
#      a second `packages:` block, or a `localPackages:` list;
#   3. a `.package(` in a manifest inside this repo;
#   4. a binary target, a system library target or a plugin in a manifest
#      (a remote binary target is downloaded at resolution and is never
#      written to Package.resolved);
#   5. a prebuilt or Carthage framework among a target's dependencies in
#      project.yml, wherever in the entry its key is written.
# It also fails on a new Package.swift or Package.resolved anywhere in the
# repo, on an app lockfile without pins, on a second folder under Vendor/,
# on a .gitmodules file, and on a project.yml that includes another spec
# file (this gate reads project.yml alone).
#
# Usage: scripts/check-deps.sh [root]
# `root` defaults to the repo this script lives in. Bash, git, find and
# python3 only, so it runs right after checkout, before Xcode is selected.
# CI runs it a second time after package resolution, to catch a lockfile
# that resolution rewrote.
#
# When a dependency is removed, delete its line below in the same pull
# request (step 5 of the remote desktop plan removes `cryptoswift`, the
# RoyalVNCKit package entry and Vendor/royalvnc/Package.swift).
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root"

# identity, then location in lower case without a trailing ".git" or "/".
# Location is pinned as well as identity: an identity is only the last part
# of the URL, so a fork under the same name would otherwise pass.
allowed_pins='bigint https://github.com/attaswift/bigint
citadel https://github.com/orlandos-nl/citadel
cryptoswift https://github.com/royalapplications/cryptoswift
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
RoyalVNCKit path Vendor/royalvnc
Meshyy url https://github.com/AaronCx/meshyy.git
PlusRemote path Packages/PlusRemote'

allowed_manifests='Packages/PlusRemote/Package.swift
Vendor/royalvnc/Package.swift'

app_lockfile='aPlusTerminal.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
# The second one is a stale copy inside the vendored tree. The build does not
# read it. If a tool rewrites it, restore it (git checkout -- <file>); never
# commit the rewrite.
allowed_lockfiles="$app_lockfile
Vendor/royalvnc/Package.resolved"

fail=0
failures=0
bad() { echo "FAIL: $1"; fail=1; failures=$((failures + 1)); }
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

# 1. Lockfiles: only the known ones, in the layout this gate reads, with
#    only known pins. The reader exits 3 when the file has no top-level
#    "pins" list: an older layout keeps its pins one level down, where they
#    would otherwise go unread.
lockfile_missing=0
if [[ ! -f $app_lockfile ]]; then
    lockfile_missing=1
    bad "$app_lockfile is missing: the app has no lockfile. It is a tracked file (\`make clean\` deletes it with the generated project). Restore it with: git checkout -- $app_lockfile"
fi
while IFS= read -r lockfile; do
    [[ -n $lockfile ]] || continue
    listed "$lockfile" "$allowed_lockfiles" \
        || bad "$lockfile: a Package.resolved outside the known two. Packages/PlusRemote has no dependencies and must not have one."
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
    print(str(pin.get("identity", "?")).lower(), location)' "$lockfile") || status=$?
    if [[ $status -eq 3 ]]; then
        bad "$lockfile: no top-level \"pins\" list. This gate reads lockfile versions 2 and 3; in any other layout the pins would go unread."
        continue
    elif [[ $status -ne 0 ]]; then
        bad "$lockfile: could not be read as a Package.resolved."
        continue
    fi
    if [[ $lockfile == "$app_lockfile" && -z $pins ]]; then
        bad "$lockfile: the pins list is empty. The app has remote packages, so its lockfile cannot be."
    fi
    while IFS= read -r pin; do
        [[ -n $pin ]] || continue
        listed "$pin" "$allowed_pins" || bad "$lockfile: pin \"$pin\" is not on the allowed list."
    done <<<"$pins"
done < <(files | grep -E '(^|/)Package\.resolved$' || true)

# 2. project.yml: only the known packages, each from its known place. Every
#    key under `packages:` is a package, whatever follows it. One with
#    neither a `url:` nor a `path:` line is printed as "unplaced" (XcodeGen
#    also reads `github: owner/repo`), and one written on a single line as
#    "inline": both fail below. The block's own key may be quoted. Every
#    block under that key is read, and a second one fails as "twice":
#    XcodeGen keeps only one of them.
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
        *)
            listed "$package" "$allowed_packages" || bad "project.yml: package \"$package\" is not on the allowed list." ;;
    esac
done <<<"$declared"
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

# 3. Manifests: only the known ones, with only the known remote dependency,
#    counted by occurrence (two can share a line), and with no target kind
#    that brings in code from elsewhere. A call is recognised with or without
#    white space before its parenthesis: both compile.
while IFS= read -r manifest; do
    [[ -n $manifest ]] || continue
    listed "$manifest" "$allowed_manifests" || bad "$manifest: a package manifest outside the known two."
done < <(files | grep -E '(^|/)Package(@swift-[0-9.]+)?\.swift$' || true)

if [[ -f Vendor/royalvnc/Package.swift ]]; then
    count=$(grep -oE '\.package[[:space:]]*\(' Vendor/royalvnc/Package.swift | grep -c . || true)
    if [[ $count -ne 1 ]] || ! grep -qF '.package(url: "https://github.com/royalapplications/CryptoSwift.git"' Vendor/royalvnc/Package.swift; then
        bad "Vendor/royalvnc/Package.swift: expected exactly one dependency, the CryptoSwift fork; found $count \".package(\" entries."
    fi
fi
if [[ -f Packages/PlusRemote/Package.swift ]]; then
    lines=$(grep -nE '\.package[[:space:]]*\(' Packages/PlusRemote/Package.swift || true)
    [[ -z $lines ]] || bad "Packages/PlusRemote/Package.swift declares a dependency; the package has none, by rule: $lines"
    grep -qE '^[[:space:]]*dependencies:[[:space:]]*\[[[:space:]]*\],?[[:space:]]*$' Packages/PlusRemote/Package.swift \
        || bad "Packages/PlusRemote/Package.swift no longer has the line \"dependencies: [],\"."
fi
while IFS= read -r manifest; do
    [[ -n $manifest && -f $manifest ]] || continue
    lines=$(grep -nE '\.(binaryTarget|systemLibrary|plugin)[[:space:]]*\(' "$manifest" || true)
    [[ -z $lines ]] || bad "$manifest declares a binary target, a system library target or a plugin. Each brings in code that Package.resolved never lists: $lines"
done <<<"$allowed_manifests"

# 4. No other way in: one vendored tree, no submodules.
[[ ! -e .gitmodules ]] || bad ".gitmodules exists: submodules are not allowed."
while IFS= read -r vendored; do
    [[ -n $vendored ]] || continue
    [[ $vendored == royalvnc ]] || bad "Vendor/$vendored: only Vendor/royalvnc is allowed."
done < <(files | sed -n 's|^Vendor/\([^/]*\)/.*|\1|p' | sort -u)

if [[ $fail -eq 0 ]]; then
    echo "OK: dependencies are the allowed list (lockfile pins, project.yml packages and target dependencies, manifests)."
elif [[ $lockfile_missing -eq 0 || $failures -gt 1 ]]; then
    # Not printed when the lockfile is all that is missing: that is restored,
    # not agreed.
    echo ""
    echo "A new dependency is a design decision. If this one was agreed, add it to"
    echo "the lists at the top of scripts/check-deps.sh in the same pull request."
fi
exit $fail
