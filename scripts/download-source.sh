#!/usr/bin/env bash
# Fetches the pinned OpenWrt source tree (hzyitc fork) into build/openwrt.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/download-source.sh [options]

Fetches the upstream OpenWrt tree at the commit pinned in configs/common/source.env.

Options:
  --dir DIR       destination directory (default: build/openwrt)
  --branch NAME   use the current tip of this upstream branch instead of the pinned commit
  --commit SHA    use this full 40-character upstream commit instead of the pinned one
  --force         delete an existing destination that is at a different commit
  -h, --help      show this help

An override makes the build UNPINNED: scripts/configure.sh still re-verifies the device
profile, the image recipe and the board-revision handling and stops if they are missing.
The environment variables SOURCE_BRANCH_OVERRIDE and SOURCE_COMMIT_OVERRIDE do the same as
--branch and --commit (the GitHub workflows use them).
EOF
}

dest="${PROJECT_ROOT}/build/openwrt"
branch_override="${SOURCE_BRANCH_OVERRIDE:-}"
commit_override="${SOURCE_COMMIT_OVERRIDE:-}"
force=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dir) dest="${2:?--dir needs a value}"; shift 2 ;;
        --branch) branch_override="${2:?--branch needs a value}"; shift 2 ;;
        --commit) commit_override="${2:?--commit needs a value}"; shift 2 ;;
        --force) force=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

load_source_env
require_cmd git

want_commit=""
pinned=1
if [[ -n "$commit_override" ]]; then
    [[ "$commit_override" =~ ^[0-9a-f]{40}$ ]] || die "--commit needs a full 40-character lowercase SHA-1 (got '${commit_override}')"
    want_commit="$commit_override"
    pinned=0
elif [[ -n "$branch_override" ]]; then
    [[ "$branch_override" =~ ^[A-Za-z0-9._/-]+$ ]] || die "invalid branch name '${branch_override}'"
    want_commit="$(git ls-remote "$SOURCE_REPO" "refs/heads/${branch_override}" | cut -f1)"
    [[ -n "$want_commit" ]] || die "branch '${branch_override}' not found in ${SOURCE_REPO}"
    pinned=0
else
    want_commit="$SOURCE_COMMIT"
fi

if (( pinned == 0 )); then
    warn "UNPINNED source: ${SOURCE_REPO} @ ${want_commit} - not the commit this project was verified against"
fi

if [[ -d "${dest}/.git" ]]; then
    current="$(git -C "$dest" rev-parse HEAD 2>/dev/null || true)"
    if [[ "$current" == "$want_commit" ]]; then
        info "source tree already at ${current} (${dest})"
        exit 0
    fi
    if (( force )); then
        [[ -n "$dest" && "$dest" != "/" ]] || die "refusing to remove '${dest}'"
        info "removing ${dest} (was at ${current:-unknown})"
        rm -rf "$dest"
    else
        die "${dest} is at ${current:-an unknown commit}, wanted ${want_commit} - use --force to replace it"
    fi
elif [[ -e "$dest" ]] && [[ -n "$(ls -A "$dest" 2>/dev/null)" ]]; then
    die "${dest} exists and is not a git checkout - use --force to replace it"
fi

mkdir -p "$dest"
git -C "$dest" init -q
git -C "$dest" remote add origin "$SOURCE_REPO"

info "fetching ${want_commit} from ${SOURCE_REPO}"
if git -C "$dest" fetch -q --depth 1 origin "$want_commit"; then
    git -C "$dest" checkout -q --detach FETCH_HEAD
else
    warn "fetching the commit directly failed - falling back to the last 500 commits of ${SOURCE_BRANCH}"
    git -C "$dest" fetch -q --depth 500 origin "$SOURCE_BRANCH" || die "cannot fetch branch ${SOURCE_BRANCH}"
    git -C "$dest" cat-file -e "${want_commit}^{commit}" 2> /dev/null \
        || die "commit ${want_commit} is not within the last 500 commits of ${SOURCE_BRANCH}"
    git -C "$dest" checkout -q --detach "$want_commit"
fi

head="$(git -C "$dest" rev-parse HEAD)"
[[ "$head" == "$want_commit" ]] || die "checked out ${head}, expected ${want_commit}"

info "source ready: ${dest}"
info "  repository : ${SOURCE_REPO}"
info "  commit     : ${head}$( ((pinned)) && printf ' (pinned)' || printf ' (UNPINNED override)')"
info "  commit date: $(git -C "$dest" log -1 --format=%cI)"
info "  version    : $(tr '\n' ' ' < "${dest}/version" 2> /dev/null || echo unknown)"
