#!/bin/bash
# Headless checks of the actual AppController and task model. The application
# entry point and Carbon hotkey adapter are replaced by the fixture harness.
# No windows, notifications, microphone, account, or real hotkeys are used.
set -euo pipefail
if [[ "$(uname -s)" != Darwin ]]; then
    echo 'SKIP: native task navigation checks require macOS.'
    exit 77
fi
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
bin_dir="${WORKLOG_CHECK_BIN_DIR:-$repo_root/.build/out/Products/Debug}"
swift_modules=(WorkLogCore Crypto ArgmaxCore WhisperKit SpeakerKit FluidAudio)
c_modules=(MachTaskSelfWrapper FastClusterWrapper)
products_ready() {
    local module
    for module in "${swift_modules[@]}"; do
        if [[ ! -f "$bin_dir/$module.o" || ! -e "$bin_dir/$module.swiftmodule" ]]; then
            return 1
        fi
    done
    for module in "${c_modules[@]}"; do
        if [[ ! -f "$bin_dir/$module.o" ]]; then
            return 1
        fi
    done
    [[ -d "$bin_dir/Sparkle.framework" ]]
}
if ! products_ready; then
    # A clean checkout has no .build products. Build them once unless the caller
    # supplied an explicit product directory to reuse.
    if [[ -z "${WORKLOG_CHECK_BIN_DIR:-}" ]]; then
        (cd "$repo_root" && swift build --disable-sandbox -c debug --product WorkLogApp)
    fi
    if ! products_ready; then
        echo "SKIP: build WorkLogApp first; missing WorkLogApp products in $bin_dir"
        exit 77
    fi
fi
build_root="$(cd "$bin_dir/../../.." 2>/dev/null && pwd || true)"
fluid_checkout=""
for candidate in "${build_root:-$repo_root/.build}/checkouts/FluidAudio" "$repo_root/.build/checkouts/FluidAudio"; do
    if [[ -d "$candidate/Sources/MachTaskSelfWrapper/include" && -d "$candidate/Sources/FastClusterWrapper/include" ]]; then
        fluid_checkout="$candidate"
        break
    fi
done
if [[ -z "$fluid_checkout" ]]; then
    echo "SKIP: build WorkLogApp first; missing FluidAudio checkout headers for $bin_dir"
    exit 77
fi
# Nested sandbox-exec is refused when this check already runs inside a sandbox.
# Disable the compiler's macro plugin sandbox only in that case; keep network
# denial for the check process whenever sandbox-exec is usable.
sandbox_available=0
if sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1; then
    sandbox_available=1
fi
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worklog-task-navigation-check.XXXXXX")"
module_cache="${WORKLOG_CHECK_MODULE_CACHE:-$repo_root/.build/maclab-module-cache}"
mkdir -p "$module_cache"
cleanup() {
    python3 - "$check_dir" <<'PY'
import pathlib, shutil, sys
folder = pathlib.Path(sys.argv[1])
if folder.name.startswith('worklog-task-navigation-check.') and folder.is_dir():
    shutil.rmtree(folder)
PY
}
trap cleanup EXIT
mkdir "$check_dir/sources" "$check_dir/products"
# Snapshot every compiler input; do not write to or compete for the app build.
for source in "$repo_root/Sources/WorkLogApp/"*.swift; do
    case "$(basename "$source")" in
        WorkLogApp.swift|GlobalHotkeys.swift) continue ;;
    esac
    cp "$source" "$check_dir/sources/"
done
cp "$repo_root/scripts/maclab/task-navigation-check.swift" "$check_dir/sources/"
cp -R "$repo_root/Sources/CSQLite" "$check_dir/CSQLite"
for module in "${swift_modules[@]}"; do
    cp "$bin_dir/$module.o" "$check_dir/products/"
    cp -R "$bin_dir/$module.swiftmodule" "$check_dir/products/"
done
for module in "${c_modules[@]}"; do
    cp "$bin_dir/$module.o" "$check_dir/products/"
done
cp -R "$fluid_checkout/Sources/MachTaskSelfWrapper/include" "$check_dir/products/MachTaskSelfWrapper"
cp -R "$fluid_checkout/Sources/FastClusterWrapper/include" "$check_dir/products/FastClusterWrapper"
ditto "$bin_dir/Sparkle.framework" "$check_dir/products/Sparkle.framework"
swiftc_args=(-D DEBUG -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
    -I "$check_dir/products" \
    -I "$check_dir/products/MachTaskSelfWrapper" \
    -I "$check_dir/products/FastClusterWrapper" \
    -I "$check_dir/CSQLite" -lsqlite3 \
    -F "$check_dir/products" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$check_dir/products" \
    "$check_dir/products/WorkLogCore.o" "$check_dir/products/Crypto.o" \
    "$check_dir/products/ArgmaxCore.o" "$check_dir/products/WhisperKit.o" \
    "$check_dir/products/SpeakerKit.o" "$check_dir/products/FluidAudio.o" \
    "$check_dir/products/MachTaskSelfWrapper.o" "$check_dir/products/FastClusterWrapper.o" \
    -lc++ \
    "$check_dir/sources/"*.swift -o "$check_dir/check")
if [[ "$sandbox_available" == 0 ]]; then
    swiftc_args=(-disable-sandbox "${swiftc_args[@]}")
fi
CLANG_MODULE_CACHE_PATH="$module_cache" SWIFT_MODULECACHE_PATH="$module_cache" \
    xcrun swiftc "${swiftc_args[@]}"
if [[ "$sandbox_available" == 1 ]]; then
    WORKLOG_DIAGNOSTICS_DISABLED=1 sandbox-exec -p '(version 1)(allow default)(deny network*)' \
        "$check_dir/check" --ui-test-fixture many
else
    WORKLOG_DIAGNOSTICS_DISABLED=1 "$check_dir/check" --ui-test-fixture many
fi
