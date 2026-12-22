#!/usr/bin/env bash
# Shared helpers for the Xiaomi AX3000 CR8808 firmware project scripts.
# Sourced by scripts/*.sh - never executed directly.
# shellcheck shell=bash

if [[ -n "${XCR_COMMON_LOADED:-}" ]]; then
    return 0
fi
XCR_COMMON_LOADED=1

COMMON_SH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${COMMON_SH_DIR}/../.." && pwd)"
export PROJECT_ROOT

_ts() { date -u +%H:%M:%S; }

info() { printf '[%s] INFO  %s\n' "$(_ts)" "$*"; }

warn() {
    printf '[%s] WARN  %s\n' "$(_ts)" "$*" >&2
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then printf '::warning::%s\n' "$*"; fi
}

die() {
    printf '[%s] ERROR %s\n' "$(_ts)" "$*" >&2
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then printf '::error::%s\n' "$*"; fi
    exit 1
}

require_cmd() {
    local c
    for c in "$@"; do
        command -v "$c" >/dev/null 2>&1 || die "required command not found: ${c}"
    done
}

# Loads the pinned upstream versions (configs/common/source.env).
load_source_env() {
    local f="${PROJECT_ROOT}/configs/common/source.env"
    [[ -r "$f" ]] || die "missing ${f}"
    # shellcheck source=/dev/null
    source "$f"
}

# Loads configs/<rev>/board-settings/board.env after checking the revision name.
load_board_env() {
    local rev="${1:-}"
    case "$rev" in
        M81 | M79) ;;
        *) die "board revision must be M81 or M79 (got '${rev}')" ;;
    esac
    local f="${PROJECT_ROOT}/configs/${rev}/board-settings/board.env"
    [[ -r "$f" ]] || die "missing ${f}"
    # shellcheck source=/dev/null
    source "$f"
    [[ "${BOARD_REVISION}" == "$rev" ]] || die "${f} declares BOARD_REVISION=${BOARD_REVISION}, expected ${rev}"
}

project_version() {
    tr -d '[:space:]' < "${PROJECT_ROOT}/VERSION"
}

check_build_type() {
    case "${1:-}" in
        factory | sysupgrade | both) ;;
        *) die "build type must be factory, sysupgrade or both (got '${1:-}')" ;;
    esac
}

sha256_of() {
    sha256sum "$1" | cut -d' ' -f1
}
