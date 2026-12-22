#!/usr/bin/env bash
# Prepares the OpenWrt tree for ONE board revision:
#   verify upstream facts -> target patches -> feeds -> package patches -> Argon theme ->
#   files/ overlay + build info -> .config -> make defconfig -> post-config verification.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/configure.sh --revision M81|M79 [options]

Options:
  --revision REV       board revision to configure (required)
  --source-dir DIR     OpenWrt tree from scripts/download-source.sh (default: build/openwrt)
  --build-type TYPE    factory | sysupgrade | both (recorded in the build info; default: both)
  --skip-feeds         do not run "feeds update/install" (tree already prepared)
  --no-defconfig       write .config but do not run "make defconfig"
  -h, --help           show this help

Environment: DL_CACHE_DIR makes <source-dir>/dl a symlink to that directory (CI download cache).
EOF
}

rev=""
src="${PROJECT_ROOT}/build/openwrt"
build_type="${BUILD_TYPE:-both}"
skip_feeds=0
no_defconfig=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --revision) rev="${2:?--revision needs a value}"; shift 2 ;;
        --source-dir) src="${2:?--source-dir needs a value}"; shift 2 ;;
        --build-type) build_type="${2:?--build-type needs a value}"; shift 2 ;;
        --skip-feeds) skip_feeds=1; shift ;;
        --no-defconfig) no_defconfig=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

[[ -n "$rev" ]] || { usage >&2; die "--revision is required"; }
load_source_env
load_board_env "$rev"
check_build_type "$build_type"
require_cmd git make patch sed awk python3

[[ -d "${src}/target/linux" ]] || die "${src} is not an OpenWrt tree - run scripts/download-source.sh first"
src="$(cd "$src" && pwd)"
log_dir="${PROJECT_ROOT}/logs/${rev}"
mkdir -p "$log_dir"

head_commit="$(git -C "$src" rev-parse HEAD)"
pinned="no"
[[ "$head_commit" == "$SOURCE_COMMIT" ]] && pinned="yes"

info "configuring board revision ${rev} (${BOARD_LABEL}) in ${src}"
info "source commit ${head_commit} (pinned: ${pinned}), build type ${build_type}"

# ---- 1. Upstream facts this project depends on --------------------------------------------
"${SCRIPT_DIR}/validate.sh" --source "$src" --revision "$rev"

# ---- helpers --------------------------------------------------------------------------------
apply_patch_dir() {
    local kind="$1" base="${PROJECT_ROOT}/patches/$1" dir patch_file count=0
    local -a dirs=("$base")
    [[ -d "${base}/${rev}" ]] && dirs+=("${base}/${rev}")
    for dir in "${dirs[@]}"; do
        while IFS= read -r -d '' patch_file; do
            if patch -p1 -d "$src" --dry-run -R -s -f < "$patch_file" > /dev/null 2>&1; then
                info "patch already applied: ${patch_file#"${PROJECT_ROOT}"/}"
            elif patch -p1 -d "$src" --dry-run -s -f < "$patch_file" > /dev/null 2>&1; then
                patch -p1 -d "$src" --no-backup-if-mismatch -s < "$patch_file" \
                    || die "applying ${patch_file#"${PROJECT_ROOT}"/} failed"
                info "patch applied: ${patch_file#"${PROJECT_ROOT}"/}"
            else
                die "patch does not apply to this source tree: ${patch_file#"${PROJECT_ROOT}"/}"
            fi
            count=$((count + 1))
        done < <(find "$dir" -maxdepth 1 -type f -name '*.patch' -print0 | sort -z)
    done
    info "${count} ${kind} patch(es) processed"
}

# Same pins as the upstream feeds.conf.default, fetched from the GitHub mirrors
# (the commit hashes are identical on git.openwrt.org and on GitHub).
write_feeds_conf() {
    local default="${src}/feeds.conf.default"
    [[ -r "$default" ]] || die "missing ${default}"
    sed -E \
        -e 's#https://git\.openwrt\.org/feed/packages\.git#https://github.com/openwrt/packages.git#' \
        -e 's#https://git\.openwrt\.org/project/luci\.git#https://github.com/openwrt/luci.git#' \
        -e 's#https://git\.openwrt\.org/feed/routing\.git#https://github.com/openwrt/routing.git#' \
        -e 's#https://git\.openwrt\.org/feed/telephony\.git#https://github.com/openwrt/telephony.git#' \
        "$default" > "${src}/feeds.conf"
    info "feeds.conf:"
    sed 's/^/    /' "${src}/feeds.conf"
}

fetch_pinned_repo() {
    local url="$1" commit="$2" dest="$3"
    rm -rf "$dest"
    mkdir -p "$dest"
    git -C "$dest" init -q
    git -C "$dest" remote add origin "$url"
    git -C "$dest" fetch -q --depth 1 origin "$commit" || die "cannot fetch ${commit} from ${url}"
    git -C "$dest" checkout -q --detach FETCH_HEAD
    [[ "$(git -C "$dest" rev-parse HEAD)" == "$commit" ]] || die "unexpected commit in ${dest}"
    rm -rf "${dest}/.git"
}

install_overlay() {
    local info_file
    rm -rf "${src}/files"
    mkdir -p "${src}/files"
    cp -a "${PROJECT_ROOT}/files/." "${src}/files/"
    chmod 0755 "${src}"/files/etc/uci-defaults/*
    info_file="${src}/files/etc/xiaomi-cr8808-build-info"
    cat > "$info_file" <<EOF
PROJECT_NAME=${PROJECT_NAME}
PROJECT_VERSION=$(project_version)
BOARD_REVISION=${BOARD_REVISION}
BOARD_LABEL=${BOARD_LABEL}
EXPECTED_PA_TYPE=${EXPECTED_PA_TYPE}
EXPECTED_ATH11K_BOARD_ID=${EXPECTED_ATH11K_BOARD_ID}
DEVICE_PROFILE=${DEVICE_PROFILE}
SOURCE_REPO=${SOURCE_REPO}
SOURCE_COMMIT=${head_commit}
SOURCE_PINNED=${pinned}
SOURCE_COMMIT_DATE=$(git -C "$src" log -1 --format=%cI)
ARGON_THEME=${ARGON_THEME_TAG}
EOF
    info "overlay installed ($(find "${src}/files" -type f | wc -l) files)"
}

link_download_cache() {
    [[ -n "${DL_CACHE_DIR:-}" ]] || return 0
    mkdir -p "$DL_CACHE_DIR"
    if [[ -L "${src}/dl" ]]; then
        ln -sfn "$DL_CACHE_DIR" "${src}/dl"
    elif [[ -e "${src}/dl" ]] && [[ -n "$(ls -A "${src}/dl" 2> /dev/null)" ]]; then
        warn "${src}/dl already holds files - not replacing it with ${DL_CACHE_DIR}"
        return 0
    else
        rm -rf "${src}/dl"
        ln -sfn "$DL_CACHE_DIR" "${src}/dl"
    fi
    info "download cache: ${src}/dl -> ${DL_CACHE_DIR}"
}

assemble_config() {
    local out="${src}/.config" line
    {
        printf '# Generated by scripts/configure.sh for board revision %s - do not edit by hand.\n' "$rev"
        printf '# Inputs: configs/common/firmware.config, configs/%s/diffconfig, configs/common/packages.txt\n\n' "$rev"
        cat "${PROJECT_ROOT}/configs/common/firmware.config"
        printf '\n'
        cat "${PROJECT_ROOT}/configs/${rev}/diffconfig"
        printf '\n# ---- packages (configs/common/packages.txt) ----\n'
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"
            line="${line//[[:space:]]/}"
            [[ -n "$line" ]] || continue
            if [[ "$line" == -* ]]; then
                printf '# CONFIG_PACKAGE_%s is not set\n' "${line#-}"
            else
                printf 'CONFIG_PACKAGE_%s=y\n' "$line"
            fi
        done < "${PROJECT_ROOT}/configs/common/packages.txt"
    } > "$out"
    info "wrote ${out} ($(wc -l < "$out") lines)"
}

# ---- 2. Target patches (before feeds) ---------------------------------------------------------
apply_patch_dir target

# ---- 3. Feeds ----------------------------------------------------------------------------------
write_feeds_conf
if (( skip_feeds )); then
    info "feeds update/install skipped (--skip-feeds)"
else
    info "updating feeds (this clones the pinned feed commits; full output in ${log_dir}/feeds-update.log)"
    (cd "$src" && ./scripts/feeds update -a) > "${log_dir}/feeds-update.log" 2>&1 \
        || { tr '\r' '\n' < "${log_dir}/feeds-update.log" | tail -n 30; die "feeds update failed"; }
    tr '\r' '\n' < "${log_dir}/feeds-update.log" | grep -E '^(Updating|Cloning|Create index|Checking out)' | sed 's/^/    /' || true
    info "installing feeds"
    (cd "$src" && ./scripts/feeds install -a) > "${log_dir}/feeds-install.log" 2>&1 \
        || { tail -n 30 "${log_dir}/feeds-install.log"; die "feeds install failed"; }
fi

# ---- 4. Argon theme (pinned commits, placed in package/) -----------------------------------------
info "fetching luci-theme-argon ${ARGON_THEME_TAG} (${ARGON_THEME_COMMIT:0:12})"
fetch_pinned_repo "$ARGON_THEME_URL" "$ARGON_THEME_COMMIT" "${src}/package/luci-theme-argon"
info "fetching luci-app-argon-config (${ARGON_CONFIG_COMMIT:0:12})"
fetch_pinned_repo "$ARGON_CONFIG_URL" "$ARGON_CONFIG_COMMIT" "${src}/package/luci-app-argon-config"

# ---- 5. Package patches (after feeds and Argon) ----------------------------------------------------
apply_patch_dir packages

# ---- 6. Overlay, download cache, .config -----------------------------------------------------------
install_overlay
link_download_cache
assemble_config

if (( no_defconfig )); then
    info "make defconfig skipped (--no-defconfig)"
    exit 0
fi

info "running make defconfig"
(cd "$src" && make defconfig) 2>&1 | tee "${log_dir}/defconfig.log" | tail -n 5
cp "${src}/.config" "${log_dir}/config.final"
(cd "$src" && ./scripts/diffconfig.sh > "${log_dir}/diffconfig.final") 2> /dev/null \
    || warn "scripts/diffconfig.sh failed (non-fatal)"

# ---- 7. Verify what defconfig really produced ---------------------------------------------------------
"${SCRIPT_DIR}/validate.sh" --post-config "$src" --revision "$rev"

info "configuration for ${rev} is ready: run scripts/build.sh --revision ${rev} --stage download (then compile)"
