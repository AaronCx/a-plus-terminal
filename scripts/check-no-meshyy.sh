#!/usr/bin/env bash
# check-no-meshyy.sh <path/to/aPlusTerminal.app> — prove meshyy is compiled
# OUT of an App Store candidate. Exit 0 = PASS, 1 = FAIL, 2 = bad input.
#
# Why a binary check: App Review tests the exact binary that was uploaded, and
# guideline 2.3.1 forbids hidden or dormant features, so "the toggle is off"
# is not enough — the code must not be in the binary at all. The source-level
# gates (`#if MESHYY`, the aPlusTerminalAppStore target that never links the
# Meshyy package) are what make this pass; this script is what proves they
# did, on the artifact itself. Run by CI on the simulator build of the
# aPlusTerminalAppStore scheme and by `ship-testflight.sh N --app-store` on the
# archived app before upload.
#
# Every check runs on every Mach-O in the bundle — the app binary, the widget
# appex binary, and in a Debug simulator build the `*.debug.dylib` that holds
# the actual code (the main binary there is a stub):
#   1. `strings -a` has zero case-insensitive "meshyy" hits (Swift type names
#      and @Observable backing fields survive dead-stripping, so this only
#      passes when the package is unlinked AND every meshyy symbol is gated);
#   2. none of the meshyy / scroll-trace UI copy needles appear (also checked
#      in the bundle's text resources — the bundled privacy policy ships), and
#      no scroll-trace type or symbol name does (ScrollTraceStore,
#      scrollTraceEnabled, ScrollGestureTracer, BuildChannel, … in any case:
#      like "meshyy", type names survive -O, so these hold on an archive too).
#      The same goes for the other beta-only diagnostic, the Monitor telemetry
#      overlay: its Settings copy and its type and symbol names
#      (VNCFrameTelemetry, VNCTelemetryOverlay, vncTelemetryOverlay); and for
#      the beta-only switch to our own VNC client: its Settings label, its
#      type (VNCBackendChoice), and PlusRFB itself, every symbol, type name
#      and string of the module, until step 5 makes it the default; and the
#      same for PlusARD, our own Apple Screen Sharing client, and its Mac
#      monitor switch (VNCMacBackendChoice), until 6f;
#   3. no Meshyy framework or file anywhere in the bundle;
#   4. `otool -L` links nothing Meshyy;
#   5. no QUIC symbol is imported from Network.framework. Plain "quic" STRINGS
#      are NOT checked on purpose: NIOCore (QUICBinaryEncodingStrategy) and
#      BoringSSL (QUIC_INTERNAL_ERROR, …) carry them, in build 43 too, and
#      neither can open a QUIC connection — only Network.framework's
#      NWProtocolQUIC can, and only meshyy ever imported it.
# Plus, on the app's Info.plist and both PrivacyInfo.xcprivacy files:
#   6. the NS*UsageDescription keys are exactly {NSLocalNetworkUsageDescription,
#      NSMicrophoneUsageDescription, NSSpeechRecognitionUsageDescription} and
#      ITSAppUsesNonExemptEncryption is false (export-compliance Lane A);
#   7. NSPrivacyCollectedDataTypes is empty and NSPrivacyTracking is false.
#
# UDP that REMAINS in the App Store binary, shipped since 1.0.3 and not meshyy:
#   - Wake-on-LAN: aPlusTerminal/Network/WakeOnLAN.swift sends the magic
#     packet over NWConnection(.udp) to the LAN broadcast address, only when
#     the user taps Wake.
#   - Bonjour/mDNS: aPlusTerminal/Network/BonjourBrowser.swift browses
#     _ssh._tcp. with NWBrowser (multicast DNS on the local network), only on
#     the Add Server discovery screen.
# Neither is QUIC and neither leaves the local network.
#
# Limits, read before trusting a PASS:
#   - Run it on an UNOPTIMIZED (-Onone, Debug) build as well as the archive.
#     A Release (-O) binary folds Swift string literals of 15 bytes or fewer
#     into immediates that `strings` cannot see, so on an archive the short
#     needles ("Use meshyy", "meshyyd", "Still Running", "Resume Session",
#     "Scroll trace", "vnc.telemetry") prove nothing. CI and
#     `ship-testflight.sh --app-store` run it on the Debug simulator build for
#     that reason; type names and longer copy are still visible in Release.
#   - Absolute build paths compiled into the binary (BoringSSL's __FILE__
#     strings under SourcePackages/checkouts/swift-crypto survive Release) are
#     cut back to the part from their first SourcePackages/ or Build/ on, so
#     a DerivedData directory with "meshyy" in its name cannot fail the check,
#     while a checkout of the meshyy package itself
#     (SourcePackages/checkouts/meshyy) still does. Any other absolute path is
#     kept whole: a source checkout whose own path contains "meshyy" fails
#     (on the safe side).
#
# `test && pass || fail` is a real if/else here: pass() only echoes.
# shellcheck disable=SC2015
set -uo pipefail

app="${1:-}"
if [[ -z "$app" || ! -f "$app/Info.plist" ]]; then
    echo "usage: $0 <path/to/aPlusTerminal.app>" >&2
    exit 2
fi
app="${app%/}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

fails=()
pass() { echo "  PASS  $1"; }
fail() { echo "  FAIL  $1"; fails+=("$1"); }

# Exact UI copy, case-sensitive ("Still Running" lower-cased is legitimate
# SSH copy: "Your work is still running on the server").
copy_needles=("Use meshyy" "meshyyd" "Resuming your session" "Still Running" "Resume Session"
              "Scroll trace" "Record scroll trace" "aplus-scroll-trace")
# Monitor telemetry overlay (VNC frame statistics, Settings → Diagnostics): the
# toggle's label, a phrase from its footer, and the overlay's accessibility id.
# The first two are longer than 15 bytes, so they also hold on an archive.
copy_needles+=("Monitor telemetry overlay" "frame statistics on the Monitor screen" "vnc.telemetry")
# The Monitor's VNC backend switch (Settings → Diagnostics): the picker's
# label, 19 bytes, so it also holds on an archive.
copy_needles+=("Monitor VNC backend")
# The Mac monitor's backend switch, beside it: its label, 19 bytes.
copy_needles+=("Mac monitor backend")
# Distinctive enough to match in any case — also catches prose such as a
# privacy-policy paragraph about "the optional scroll trace". The rest are the
# scroll trace's type/symbol names (ScrollTrace*, scrollTrace*, the tracer, the
# build-channel probe that only sets its default, the SFTP send-to-inbox race):
# the trace exists to debug meshyy and is compiled out with it.
icase_needles=("scroll trace" "aplus-scroll-trace" "scrolltrace" "scrollgesturetracer"
               "buildchannel" "diagnosticuploadrace")
# Monitor telemetry: the collector and overlay types (VNCFrameTelemetry* and
# what is nested in it, such as its CallbackTimer; VNCTelemetryOverlay), the
# setting and its key (vncTelemetryOverlay, settings.vncTelemetry) and the
# DEBUG launch seam (…_TEST_VNC_TELEMETRY).
# The vendored SDK's per-message hook that feeds it (framebufferUpdateHandler,
# FramebufferUpdateInfo with its duration, readWaitDuration and byteCount, the
# opt-in measuresFramebufferUpdateReads) is NOT a needle: RoyalVNCKit is
# compiled once for both targets, and the hook is a general end-of-message
# signal with timings any client could use, not telemetry.
icase_needles+=("vncframetelemetry" "vnctelemetry" "vnc_telemetry")
# PlusRFB, our own VNC client, is linked into the beta target only until step 5
# makes it the default, and the switch that chooses it is beta-only for good:
# the module's name (in every one of its symbols and type names) and the
# switch's type and settings key (VNCBackendChoice, vncBackendChoice).
# The package (https://github.com/AaronCx/a-plus-vnc) names neither the switch
# nor anything else on these lists apart from its own modules, and only
# RemoteCore of it is linked into the App Store target. Step 5 deletes
# "plusrfb" here.
icase_needles+=("plusrfb" "vncbackendchoice")
# PlusARD the same way until 6f makes it the Mac's default: the module's name
# and the Mac monitor switch's type and key (VNCMacBackendChoice,
# vncMacBackendChoice). check-plusremote.sh leaves out "plusard" for the
# same reason as "plusrfb".
icase_needles+=("plusard" "vncmacbackend")
quic_symbols='NWProtocolQUIC|NWParametersC4quic|_nw_quic_|nw_protocol_copy_quic|nw_protocol_options_is_quic'

plist_value() {  # plist_value <plist> <key> — prints the value as JSON, or nothing
    python3 -I -c '
import json, plistlib, sys
with open(sys.argv[1], "rb") as f:
    d = plistlib.load(f)
if sys.argv[2] in d:
    print(json.dumps(d[sys.argv[2]]))' "$1" "$2"
}

executable=$(plist_value "$app/Info.plist" CFBundleExecutable | tr -d '"')
widget="$app/PlugIns/aPlusTerminalWidgets.appex"
widget_exec=$( [[ -f "$widget/Info.plist" ]] && plist_value "$widget/Info.plist" CFBundleExecutable | tr -d '"')

echo "check-no-meshyy: $app"

# Both binaries the brief names must exist, or the scan below proves nothing.
[[ -n "$executable" && -f "$app/$executable" ]] && pass "app binary present ($executable)" \
    || fail "app binary missing (CFBundleExecutable=$executable)"
[[ -n "$widget_exec" && -f "$widget/$widget_exec" ]] && pass "widget appex binary present ($widget_exec)" \
    || fail "widget appex binary missing ($widget)"

machos=()
texts=()
while IFS= read -r -d '' f; do
    if file -b "$f" | grep -q 'Mach-O'; then machos+=("$f"); else texts+=("$f"); fi
done < <(find "$app" -type f ! -path '*/_CodeSignature/*' -print0)

echo "Mach-O files scanned: ${#machos[@]}"
# strings -a, with absolute build paths cut back to SourcePackages/… or Build/…
# (see "Limits" above).
bundle_strings() {
    strings -a "$1" | perl -pe 's#^/.*?/(SourcePackages|Build)/#$1/#'
}

for bin in "${machos[@]}"; do
    rel="${bin#"$app"/}"
    s=$(bundle_strings "$bin")
    n=$(grep -ci meshyy <<<"$s")
    [[ "$n" -eq 0 ]] && pass "$rel: 0 \"meshyy\" strings" \
        || fail "$rel: $n \"meshyy\" strings, e.g. $(grep -i meshyy <<<"$s" | head -3 | tr '\n' ' ')"
    for needle in "${copy_needles[@]}"; do
        grep -qF -- "$needle" <<<"$s" && fail "$rel: UI copy \"$needle\" present"
    done
    for needle in "${icase_needles[@]}"; do
        grep -qiF -- "$needle" <<<"$s" && fail "$rel: \"$needle\" present (any case)"
    done
    libs=$(xcrun otool -L "$bin" 2>/dev/null | tail -n +2)
    grep -qi meshyy <<<"$libs" && fail "$rel: links $(grep -i meshyy <<<"$libs" | head -1 | awk '{print $1}')"
    q=$(xcrun nm -u "$bin" 2>/dev/null | grep -E "$quic_symbols" || true)
    [[ -z "$q" ]] && pass "$rel: no Network.framework QUIC imports" \
        || fail "$rel: imports QUIC ($(wc -l <<<"$q" | tr -d ' ') symbols, e.g. $(head -1 <<<"$q"))"
done

# Text resources (privacy policy, notices, profiles.json, App Intents metadata…).
text_hits=0
for f in "${texts[@]}"; do
    s=$(bundle_strings "$f")
    if grep -qi meshyy <<<"$s"; then fail "${f#"$app"/}: mentions meshyy"; text_hits=1; fi
    for needle in "${copy_needles[@]}"; do
        if grep -qF -- "$needle" <<<"$s"; then fail "${f#"$app"/}: UI copy \"$needle\" present"; text_hits=1; fi
    done
    for needle in "${icase_needles[@]}"; do
        if grep -qiF -- "$needle" <<<"$s"; then fail "${f#"$app"/}: \"$needle\" present"; text_hits=1; fi
    done
done
[[ $text_hits -eq 0 ]] && pass "${#texts[@]} non-Mach-O files: no meshyy or needle copy"

bundled=$(find "$app" -iname '*meshyy*' | sed "s|^$app/||")
[[ -z "$bundled" ]] && pass "no Meshyy framework or file in the bundle" \
    || fail "Meshyy in the bundle: $(tr '\n' ' ' <<<"$bundled")"

# Info.plist: usage strings and export compliance unchanged since 1.0.3.
usage=$(python3 -I -c '
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    d = plistlib.load(f)
print(" ".join(sorted(k for k in d if k.startswith("NS") and k.endswith("UsageDescription"))))' "$app/Info.plist")
expected="NSLocalNetworkUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription"
[[ "$usage" == "$expected" ]] && pass "Info.plist usage strings: $usage" \
    || fail "Info.plist usage strings are [$usage], expected [$expected]"
enc=$(plist_value "$app/Info.plist" ITSAppUsesNonExemptEncryption)
[[ "$enc" == "false" ]] && pass "ITSAppUsesNonExemptEncryption = false" \
    || fail "ITSAppUsesNonExemptEncryption = ${enc:-<missing>}, expected false"

for privacy in "$app/PrivacyInfo.xcprivacy" "$widget/PrivacyInfo.xcprivacy"; do
    rel="${privacy#"$app"/}"
    if [[ ! -f "$privacy" ]]; then fail "$rel missing"; continue; fi
    collected=$(plist_value "$privacy" NSPrivacyCollectedDataTypes)
    tracking=$(plist_value "$privacy" NSPrivacyTracking)
    [[ "$collected" == "[]" ]] && pass "$rel: NSPrivacyCollectedDataTypes empty" \
        || fail "$rel: NSPrivacyCollectedDataTypes = ${collected:-<missing>}"
    [[ "$tracking" == "false" ]] && pass "$rel: NSPrivacyTracking false" \
        || fail "$rel: NSPrivacyTracking = ${tracking:-<missing>}"
done

echo
if [[ ${#fails[@]} -eq 0 ]]; then
    echo "PASS: meshyy is compiled out of $(basename "$app")."
    exit 0
fi
echo "FAIL: ${#fails[@]} check(s) failed for $(basename "$app"):"
printf '  - %s\n' "${fails[@]}"
exit 1
