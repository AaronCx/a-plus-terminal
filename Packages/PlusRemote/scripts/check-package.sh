#!/usr/bin/env bash
# PlusRemote: the package's own rules, checked from inside the package.
# Copyright (c) 2026 Aaron Character. MIT licence: see LICENSE.
#
# Everything here is about the package alone and reads nothing outside its
# folder, so the script works unchanged when the folder becomes its own
# repository. What it enforces (CLAUDE.md has the reasons):
#   1. the manifest: no dependencies of any kind, three static library
#      products, their three test targets, no unsafe flags, the agreed tools
#      version;
#   2. the files every checkout must have, and the clean-room rule naming
#      each forbidden source;
#   3. imports: Apple frameworks and the package's own modules only, each
#      one on the list below;
#   4. the public interface: the API section of README.md names every public
#      declaration this script can see;
#   5. nothing personal or machine-specific in any file;
#   6. nothing in the tree that a host repository would ignore or reject.
#
# Usage: scripts/check-package.sh   (from anywhere; it finds its own folder)
#
# Written for the bash 3.2 that macOS ships.
set -euo pipefail
cd "$(dirname "$0")/.."

tools_version='// swift-tools-version: 6.2'
products='PlusARD PlusRFB RemoteCore'
test_targets='PlusARDTests PlusRFBTests RemoteCoreTests'
# Modules a source or test file may import. Extend it in the commit that
# needs the framework; a module that is not Apple's or ours never goes here.
allowed_imports='CoreGraphics Foundation IOSurface PlusARD PlusRFB RemoteCore XCTest'
forbidden_sources='LibVNC TigerVNC noVNC UltraVNC Marionette iShareScreen Pippin OrchardScreen OpenScreens'

fail=0
report() { echo "FAIL: $1"; fail=1; }

# The package's files: tracked or new, never ignored build output. Outside a
# git checkout (an exported archive) fall back to the file system.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    files=$(git ls-files --cached --others --exclude-standard -- . | while IFS= read -r f; do if [[ -f "$f" ]]; then echo "$f"; fi; done)
else
    files=$(find . -type f -not -path './.build/*' -not -path './.swiftpm/*' | sed 's|^\./||')
fi
sources=$(printf '%s\n' "$files" | grep -E '^Sources/.*\.swift$' | LC_ALL=C sort || true)
swift_files=$(printf '%s\n' "$files" | grep -E '^(Sources|Tests)/.*\.swift$' | LC_ALL=C sort || true)

# 1. The manifest.
[[ "$(head -1 Package.swift)" == "$tools_version" ]] \
    || report "Package.swift must start with '$tools_version' (read the note in the manifest before raising it)."
[[ "$(grep -c '\.package(' Package.swift || true)" == "0" ]] \
    || report "Package.swift mentions .package( : this package has no dependencies (comments count)."
grep -qE '^[[:space:]]*dependencies:[[:space:]]*\[[[:space:]]*\],?[[:space:]]*$' Package.swift \
    || report "Package.swift no longer has an empty top-level 'dependencies: []'."
if grep -qE '\.(binaryTarget|systemLibrary|plugin)\(' Package.swift; then
    report "Package.swift declares a binary target, a system library target or a plugin: each brings in code that is not this package's own source (comments count)."
fi
if grep -q 'unsafeFlags' Package.swift; then
    report "Package.swift uses unsafeFlags: a package with unsafe flags cannot be consumed by version."
fi
if grep -qE '\.dynamic|\.executable\(' Package.swift; then
    report "Package.swift declares a dynamic library or an executable: the products are three static libraries."
fi
declared_products=$(grep -oE '\.library\(name: "[A-Za-z0-9_]+"' Package.swift | sed -E 's/.*"([^"]+)"/\1/' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')
[[ "$declared_products" == "$products" ]] \
    || report "Package.swift declares the products '$declared_products'; expected '$products'."
declared_tests=$(awk '
    /\.testTarget\(/ { want = 1 }
    want && /name:[[:space:]]*"/ { name = $0; sub(/.*name:[[:space:]]*"/, "", name); sub(/".*/, "", name); print name; want = 0 }
' Package.swift | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')
[[ "$declared_tests" == "$test_targets" ]] \
    || report "Package.swift declares the test targets '$declared_tests'; expected '$test_targets'."
for target in $products $test_targets; do
    dir="Sources/$target"
    if [[ "$target" == *Tests ]]; then dir="Tests/$target"; fi
    printf '%s\n' "$swift_files" | grep -q "^$dir/" \
        || report "$dir has no Swift file: every target needs at least one."
done

# 2. Required files, and the clean-room rule.
for file in LICENSE README.md CHANGELOG.md CLAUDE.md docs/protocol/README.md docs/protocol/rfb.md; do
    [[ -s "$file" ]] || report "$file is missing or empty."
done
if [[ -f LICENSE ]]; then
    { grep -q 'MIT License' LICENSE && grep -q 'Aaron Character' LICENSE; } \
        || report "LICENSE must be the MIT License with Aaron Character as the copyright holder."
fi
if [[ -f CLAUDE.md ]]; then
    for name in $forbidden_sources; do
        grep -qF -- "$name" CLAUDE.md || report "CLAUDE.md no longer names the forbidden source '$name'."
    done
    # "Screens" the product, not only as part of "OpenScreens".
    grep -qE '(^|[^A-Za-z])Screens([^A-Za-z]|$)' CLAUDE.md \
        || report "CLAUDE.md no longer names the forbidden source 'Screens'."
fi
if [[ -f README.md ]]; then
    grep -qE '^## API' README.md || report "README.md has no '## API' section."
fi

# 3. Imports.
import_line='^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*'
bad_imports=$(printf '%s\n' "$swift_files" | while IFS= read -r file; do
    if [[ -z "$file" ]]; then continue; fi
    { grep -oE "$import_line" "$file" || true; } | awk '{ print $NF }' | LC_ALL=C sort -u | while IFS= read -r module; do
        if [[ " $allowed_imports " != *" $module "* ]]; then echo "$file imports $module"; fi
    done
done)
while IFS= read -r line; do
    if [[ -z "$line" ]]; then continue; fi
    report "$line, which is not on the allowed list (Apple frameworks and this package's own modules only)."
done <<<"$bad_imports"

# 4. The public interface is deliberate: the API section of README.md (the
#    text from the "## API" heading to the next heading of that level) names
#    every public declaration found here, so a new one cannot arrive
#    unannounced. Found:
#      - a type, a type alias, a function, a variable or a constant declared
#        at the top level of a file. Its name must start a list item of its
#        own ("- `Name` ..."): a name the section holds for another reason,
#        as a member of some type, does not count;
#      - a type or a type alias nested in a type or an extension. Its name
#        must stand in backticks, on its own or after its outer type's name
#        and a dot.
#    Refused, because no line pattern could check what they add: a public
#    extension of a type that Sources/ does not declare, and `public` or
#    `open` at the end of a line with its declaration on the next.
#    Not found: a public member (a property, a method, an initializer) added
#    to a type that is already public, a member made public inside a plain
#    extension of a type from elsewhere, and an operator. Those are for the
#    reviewer to see.
if [[ -f README.md ]]; then
    api=$(awk '/^## API([[:space:]]|$)/ { inside = 1; next } inside && /^## / { inside = 0 } inside' README.md)
    attributes='(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*'
    top_level="^${attributes}(public|open)[[:space:]]+((final|indirect|nonisolated)[[:space:]]+)*(class|struct|enum|protocol|actor|typealias|func|var|let)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*"
    nested="^[[:space:]]+${attributes}(public|open)[[:space:]]+((final|indirect)[[:space:]]+)*(class|struct|enum|protocol|actor|typealias)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*"
    # The last word of every match of a pattern in Sources/, once each.
    last_words() {  # last_words <extended regex>
        printf '%s\n' "$sources" | while IFS= read -r file; do
            if [[ -z "$file" ]]; then continue; fi
            { grep -oE "$1" "$file" || true; } | awk '{ print $NF }'
        done | LC_ALL=C sort -u
    }
    missing=$(
        last_words "$top_level" | while IFS= read -r name; do
            # "public class func name": the word after "class" is not a type.
            if [[ -z "$name" || "$name" == func || "$name" == var || "$name" == let || "$name" == subscript ]]; then continue; fi
            grep -qE -- "^[[:space:]]*[-*][[:space:]]+\`$name([^A-Za-z0-9_]|\$)" <<<"$api" \
                || echo "has no list item that starts with the public declaration \`$name\` (\"- \`$name\` ...\")."
        done
        last_words "$nested" | while IFS= read -r name; do
            if [[ -z "$name" || "$name" == func || "$name" == var || "$name" == let || "$name" == subscript ]]; then continue; fi
            grep -qE -- "[\`.]$name([^A-Za-z0-9_]|\$)" <<<"$api" \
                || echo "does not mention the public declaration \`$name\`."
        done
    )
    while IFS= read -r line; do
        if [[ -z "$line" ]]; then continue; fi
        report "README.md's API section $line"
    done <<<"$missing"

    own_types=$(last_words '(^|[[:space:]])(class|struct|enum|protocol|actor|typealias)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*')
    unreadable=$(printf '%s\n' "$sources" | while IFS= read -r file; do
        if [[ -z "$file" ]]; then continue; fi
        { grep -nE "^[[:space:]]*${attributes}(public|open)[[:space:]]+extension[[:space:]]+[A-Za-z_]" "$file" || true; } | while IFS= read -r hit; do
            extended=$(printf '%s\n' "${hit#*:}" | sed -E 's/^.*extension[[:space:]]+([A-Za-z_][A-Za-z0-9_]*).*$/\1/')
            grep -qxF -- "$extended" <<<"$own_types" \
                || echo "$file:${hit%%:*}: a public extension of \`$extended\`, a type this package does not declare. The README check cannot see what it adds: put the members on a type of the package."
        done
        { grep -nE "^[[:space:]]*${attributes}(public|open)([[:space:]]+(final|indirect|nonisolated|static|class|override|mutating))*[[:space:]]*(//.*)?\$" "$file" || true; } | while IFS= read -r hit; do
            echo "$file:${hit%%:*}: \`public\` or \`open\` ends the line. Write the declaration on the same line, where the README check can read it."
        done
    done)
    while IFS= read -r line; do
        if [[ -z "$line" ]]; then continue; fi
        report "$line"
    done <<<"$unreadable"
fi

# 5. Nothing personal or machine-specific (CLAUDE.md, "No secrets, no
#    personal hosts"). Every file is read, a captured stream included (-a),
#    and a hit is reported by file and line only, so that the log of a failed
#    run does not repeat what must not be published.
personal='/Users/|/home/[a-z]|\.ts\.net|[A-Za-z0-9-]+\.(local|lan|home\.arpa)([^A-Za-z0-9_-]|$)|(^|[^0-9.])(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01])|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)'
personal_hits=$(printf '%s\n' "$files" | while IFS= read -r file; do
    if [[ -z "$file" || "$file" == "scripts/check-package.sh" ]]; then continue; fi
    { LC_ALL=C grep -naE "$personal" "$file" || true; } | LC_ALL=C cut -d: -f1 | sed "s|^|$file:|"
done)
while IFS= read -r line; do
    if [[ -z "$line" ]]; then continue; fi
    report "$line: a home folder, a private address, a tailnet name or a local host name. Use example.invalid, 192.0.2.1 or a relative path."
done <<<"$personal_hits"

# 6. Nothing a host repository would ignore or reject.
if printf '%s\n' "$files" | grep -qx 'Package.resolved'; then
    report "Package.resolved is tracked: a package with no dependencies has no lockfile."
fi
swallowed=$(printf '%s\n' "$files" | grep -E '(^|/)(build|dist|out|DerivedData)/|\.log$' || true)
while IFS= read -r file; do
    if [[ -z "$file" ]]; then continue; fi
    report "$file: folders named build, dist, out or DerivedData and files ending in .log are ignored or rejected by the repositories this package lives in."
done <<<"$swallowed"
links=$(find . -type l -not -path './.build/*' -not -path './.swiftpm/*' 2>/dev/null || true)
while IFS= read -r link; do
    if [[ -z "$link" ]]; then continue; fi
    report "$link is a symbolic link: the package may not point outside its folder."
done <<<"$links"

if [[ $fail -eq 0 ]]; then
    echo "OK: PlusRemote keeps its own rules ($(printf '%s\n' "$swift_files" | grep -c . || true) Swift files)."
fi
exit $fail
