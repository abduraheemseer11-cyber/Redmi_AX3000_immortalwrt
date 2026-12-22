#!/usr/bin/env bash
# Orchestrates a firmware build for one board revision. Each stage can run on its own,
# which is how the GitHub workflow calls it (one visible step per stage).
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/build.sh --revision M81|M79 [options]

Options:
  --revision REV      board revision (required)
  --stage STAGE       all | source | configure | download | compile | package   (default: all)
  --build-type TYPE   factory | sysupgrade | both   (default: both)
  --source-dir DIR    OpenWrt tree location (default: build/openwrt)
  --jobs N            compile jobs (default: number of CPUs)
  -h, --help          show this help

Stages: source (fetch pinned tree) -> configure (feeds, Argon, overlay, defconfig, checks) ->
download (package sources) -> compile (make) -> package (release/<REV>/ with checksums+manifest).
Nothing in this script ever flashes a device.
EOF
}

rev=""
stage="all"
build_type="${BUILD_TYPE:-both}"
src="${PROJECT_ROOT}/build/openwrt"
jobs="${JOBS:-$(nproc)}"
dl_jobs="${DL_JOBS:-8}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --revision) rev="${2:?--revision needs a value}"; shift 2 ;;
        --stage) stage="${2:?--stage needs a value}"; shift 2 ;;
        --build-type) build_type="${2:?--build-type needs a value}"; shift 2 ;;
        --source-dir) src="${2:?--source-dir needs a value}"; shift 2 ;;
        --jobs) jobs="${2:?--jobs needs a value}"; shift 2 ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

[[ -n "$rev" ]] || { usage >&2; die "--revision is required"; }
case "$stage" in
    all | source | configure | download | compile | package) ;;
    *) die "unknown stage '${stage}'" ;;
esac
load_source_env
load_board_env "$rev"
check_build_type "$build_type"
require_cmd git make

log_dir="${PROJECT_ROOT}/logs/${rev}"
mkdir -p "$log_dir"

collect_logs() {
    # keep the per-package OpenWrt logs and the final .config next to our own logs
    if [[ -d "${src}/logs" ]]; then
        tar -czf "${log_dir}/openwrt-package-logs.tar.gz" -C "$src" logs 2> /dev/null || true
    fi
    if [[ -f "${src}/.config" ]]; then
        cp -f "${src}/.config" "${log_dir}/config.last" 2> /dev/null || true
    fi
}
trap collect_logs EXIT

stage_source() {
    "${SCRIPT_DIR}/download-source.sh" --dir "$src"
}

stage_configure() {
    "${SCRIPT_DIR}/configure.sh" --revision "$rev" --source-dir "$src" --build-type "$build_type"
}

stage_download() {
    info "downloading package sources (-j${dl_jobs})"
    if ! make -C "$src" download -j"$dl_jobs" 2>&1 | tee "${log_dir}/download.log"; then
        warn "parallel download failed - retrying serially"
        make -C "$src" download -j1 V=s 2>&1 | tee -a "${log_dir}/download.log" \
            || die "package download failed (see ${log_dir}/download.log)"
    fi
    # a failed fetch leaves tiny files behind: remove them and fetch again
    if [[ -n "$(find "${src}/dl/" -maxdepth 1 -type f -size -1024c -print -quit 2> /dev/null)" ]]; then
        warn "removing truncated downloads and fetching them again"
        find "${src}/dl/" -maxdepth 1 -type f -size -1024c -print -delete
        make -C "$src" download -j"$dl_jobs" 2>&1 | tee -a "${log_dir}/download.log" \
            || die "package download failed (see ${log_dir}/download.log)"
    fi
}

stage_compile() {
    info "compiling with -j${jobs}"
    if ! make -C "$src" -j"$jobs" 2>&1 | tee "${log_dir}/build.log"; then
        warn "parallel build failed - re-running serially with V=s to show the failing step"
        make -C "$src" -j1 V=s 2>&1 | tee "${log_dir}/build-retry.log" | tail -n 300 || true
        die "OpenWrt build failed for ${rev} (logs: ${log_dir})"
    fi
}

stage_package() {
    "${SCRIPT_DIR}/package-release.sh" --revision "$rev" --source-dir "$src" --build-type "$build_type"
}

case "$stage" in
    source) stage_source ;;
    configure) stage_configure ;;
    download) stage_download ;;
    compile) stage_compile ;;
    package) stage_package ;;
    all)
        stage_source
        stage_configure
        stage_download
        stage_compile
        stage_package
        ;;
esac

info "stage '${stage}' for ${rev} finished"
