#!/usr/bin/env bash
# Collects the firmware of one board revision into release/<REV>/ with checksums and manifest.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/package-release.sh --revision M81|M79 [options]

Options:
  --revision REV      board revision (required)
  --source-dir DIR    built OpenWrt tree (default: build/openwrt)
  --build-type TYPE   factory | sysupgrade | both (default: both)
  --out-dir DIR       output directory (default: release/<REV>)
  -h, --help          show this help

The pinned device profile produces a single UBI image. "factory" and "sysupgrade" are two
labels for it: both files are byte-identical copies, because the upstream sysupgrade code only
accepts that UBI file. Files written (prefix OpenWrt-Xiaomi-AX3000-CR8808-<REV>):
  -factory.ubi, -sysupgrade.ubi (+ .sha256 each), -build.config, -feeds.conf,
  -upstream-sha256sums.txt, -manifest.json, -manifest.txt, -SHA256SUMS
EOF
}

rev=""
src="${PROJECT_ROOT}/build/openwrt"
build_type="${BUILD_TYPE:-both}"
out=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --revision) rev="${2:?--revision needs a value}"; shift 2 ;;
        --source-dir) src="${2:?--source-dir needs a value}"; shift 2 ;;
        --build-type) build_type="${2:?--build-type needs a value}"; shift 2 ;;
        --out-dir) out="${2:?--out-dir needs a value}"; shift 2 ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

[[ -n "$rev" ]] || { usage >&2; die "--revision is required"; }
load_source_env
load_board_env "$rev"
check_build_type "$build_type"
[[ -n "$out" ]] || out="${PROJECT_ROOT}/release/${rev}"

bindir="${src}/bin/targets/${TARGET}/${SUBTARGET}"
image="${bindir}/${UPSTREAM_IMAGE_NAME}"
if [[ ! -f "$image" ]]; then
    ls -la "$bindir" 2> /dev/null || true
    die "expected image not found: ${image}"
fi

magic="$(head -c 4 "$image" | tr -d '\0')"
[[ "$magic" == "UBI#" ]] || die "${image} does not start with the UBI magic 'UBI#' - refusing to package it"
size="$(stat -c %s "$image")"
(( size >= 4 * 1024 * 1024 )) || die "${image} is only ${size} bytes - far too small for a firmware image"

rm -rf "$out"
mkdir -p "$out"
prefix="${OUTPUT_PREFIX}-${rev}"

case "$build_type" in
    factory | both) cp "$image" "${out}/${prefix}-factory.ubi" ;;
esac
case "$build_type" in
    sysupgrade | both) cp "$image" "${out}/${prefix}-sysupgrade.ubi" ;;
esac

[[ -f "${src}/.config" ]] && cp "${src}/.config" "${out}/${prefix}-build.config"
[[ -f "${src}/feeds.conf" ]] && cp "${src}/feeds.conf" "${out}/${prefix}-feeds.conf"
[[ -f "${bindir}/sha256sums" ]] && cp "${bindir}/sha256sums" "${out}/${prefix}-upstream-sha256sums.txt"

# the checksum recorded by OpenWrt's own build must agree with the file we copied
if [[ -f "${bindir}/sha256sums" ]]; then
    upstream_sum="$(grep -F "$UPSTREAM_IMAGE_NAME" "${bindir}/sha256sums" | cut -d' ' -f1 || true)"
    if [[ -n "$upstream_sum" && "$upstream_sum" != "$(sha256_of "$image")" ]]; then
        die "SHA-256 of ${UPSTREAM_IMAGE_NAME} differs from OpenWrt's own sha256sums"
    fi
fi

for file in "${out}"/*.ubi; do
    (cd "$out" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256")
done

"${SCRIPT_DIR}/generate-manifest.sh" --revision "$rev" --source-dir "$src" --out-dir "$out" --build-type "$build_type"

sums_tmp="$(mktemp)"
(cd "$out" && find . -maxdepth 1 -type f -printf '%P\n' | sort | xargs sha256sum) > "$sums_tmp"
mv "$sums_tmp" "${out}/${prefix}-SHA256SUMS"
chmod 0644 "${out}/${prefix}-SHA256SUMS"

info "release files for ${rev} in ${out}:"
find "$out" -maxdepth 1 -type f -printf '    %f  (%s bytes)\n' | sort
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
        printf '### %s - board revision %s\n\n```\n' "$PROJECT_NAME" "$rev"
        cat "${out}/${prefix}-manifest.txt"
        printf '```\n'
    } >> "$GITHUB_STEP_SUMMARY"
fi
