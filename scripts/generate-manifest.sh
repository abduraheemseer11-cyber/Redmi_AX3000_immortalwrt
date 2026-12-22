#!/usr/bin/env bash
# Writes manifest.json and manifest.txt for one packaged build into the release directory.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/generate-manifest.sh --revision M81|M79 --source-dir DIR --out-dir DIR [--build-type TYPE]

Reads the pinned versions (configs/common/source.env), the board settings, the resolved feeds
and the images in OUT_DIR and writes <prefix>-<REV>-manifest.json and .txt there
(prefix = OpenWrt-Xiaomi-AX3000-CR8808).
EOF
}

rev=""
src=""
out=""
build_type="${BUILD_TYPE:-both}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --revision) rev="${2:?--revision needs a value}"; shift 2 ;;
        --source-dir) src="${2:?--source-dir needs a value}"; shift 2 ;;
        --out-dir) out="${2:?--out-dir needs a value}"; shift 2 ;;
        --build-type) build_type="${2:?--build-type needs a value}"; shift 2 ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

[[ -n "$rev" && -n "$src" && -n "$out" ]] || { usage >&2; die "--revision, --source-dir and --out-dir are required"; }
load_source_env
load_board_env "$rev"
check_build_type "$build_type"
require_cmd python3 git
[[ -d "$out" ]] || die "output directory ${out} does not exist"

head_commit="$(git -C "$src" rev-parse HEAD)"
pinned="false"
[[ "$head_commit" == "$SOURCE_COMMIT" ]] && pinned="true"
config_sha=""
[[ -f "${src}/.config" ]] && config_sha="$(sha256_of "${src}/.config")"

export XCR_REV="$rev" XCR_OUT="$out" XCR_SRC="$src" XCR_BUILD_TYPE="$build_type"
export XCR_HEAD="$head_commit" XCR_PINNED="$pinned" XCR_CONFIG_SHA="$config_sha"
XCR_VERSION="$(project_version)"
export XCR_VERSION
export XCR_PROJECT="$PROJECT_NAME" XCR_PREFIX="$OUTPUT_PREFIX" XCR_LABEL="$BOARD_LABEL"
export XCR_SOURCE_REPO="$SOURCE_REPO" XCR_SOURCE_BRANCH="$SOURCE_BRANCH" XCR_SOURCE_TAG="$SOURCE_RELEASE_TAG"
export XCR_OPENWRT="$SOURCE_OPENWRT_VERSION" XCR_TARGET="$TARGET" XCR_SUBTARGET="$SUBTARGET" XCR_DEVICE="$DEVICE_PROFILE"
export XCR_UPSTREAM_IMAGE="$UPSTREAM_IMAGE_NAME"
export XCR_PA="$EXPECTED_PA_TYPE" XCR_BOARD_ID="$EXPECTED_ATH11K_BOARD_ID" XCR_FEM24="$FEM_24G" XCR_FEM5="$FEM_5G"
export XCR_ARGON_THEME_TAG="$ARGON_THEME_TAG" XCR_ARGON_THEME_COMMIT="$ARGON_THEME_COMMIT" XCR_ARGON_CONFIG_COMMIT="$ARGON_CONFIG_COMMIT"
export XCR_STATUS="$SUPPORT_STATUS"

python3 - <<'PY'
import datetime
import glob
import hashlib
import json
import os
import re

env = os.environ
out = env["XCR_OUT"]


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


feeds = []
feeds_conf = os.path.join(env["XCR_SRC"], "feeds.conf")
if os.path.isfile(feeds_conf):
    with open(feeds_conf, encoding="utf-8") as handle:
        for line in handle:
            match = re.match(r"^src-git\s+(\S+)\s+(\S+?)(?:\^([0-9a-f]+))?$", line.strip())
            if match:
                feeds.append({"name": match.group(1), "url": match.group(2), "commit": match.group(3)})

artifacts = []
for path in sorted(glob.glob(os.path.join(out, "*.ubi"))):
    name = os.path.basename(path)
    role = "sysupgrade" if name.endswith("-sysupgrade.ubi") else "factory"
    artifacts.append({"file": name, "role": role, "size_bytes": os.path.getsize(path), "sha256": sha256(path)})

identical = len({item["sha256"] for item in artifacts}) == 1 and len(artifacts) > 1
notes = [
    "The pinned upstream device profile produces ONE image type (nand-factory.ubi); it is used for the first "
    "installation and for sysupgrade from an existing OpenWrt, because the upstream upgrade script only accepts UBI files.",
    "The Wi-Fi board data for M81 (board id 0x24, wl_pa_type=epa) and M79 (board id 0x10, anything else) is selected "
    "at run time from the vendor factory data, so the image does not depend on the label.",
    "Built images were not flashed or tested on hardware by the build system.",
]
if identical:
    notes.append("The factory and sysupgrade files are byte-identical copies of the same image (same SHA-256).")

manifest = {
    "project": env["XCR_PROJECT"],
    "project_version": env["XCR_VERSION"],
    "board_revision": env["XCR_REV"],
    "board_label": env["XCR_LABEL"],
    "build_type": env["XCR_BUILD_TYPE"],
    "built_at_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "source": {
        "repository": env["XCR_SOURCE_REPO"],
        "branch": env["XCR_SOURCE_BRANCH"],
        "commit": env["XCR_HEAD"],
        "pinned": env["XCR_PINNED"] == "true",
        "upstream_ci_release_tag": env["XCR_SOURCE_TAG"],
        "openwrt_version": env["XCR_OPENWRT"],
    },
    "target": {
        "target": env["XCR_TARGET"],
        "subtarget": env["XCR_SUBTARGET"],
        "device_profile": env["XCR_DEVICE"],
        "upstream_image": env["XCR_UPSTREAM_IMAGE"],
    },
    "board": {
        "expected_wl_pa_type": env["XCR_PA"],
        "expected_ath11k_board_id": env["XCR_BOARD_ID"],
        "fem_2g_from_spec": env["XCR_FEM24"],
        "fem_5g_from_spec": env["XCR_FEM5"],
        "upstream_support_status": env["XCR_STATUS"],
    },
    "feeds": feeds,
    "argon": {
        "luci-theme-argon": {"tag": env["XCR_ARGON_THEME_TAG"], "commit": env["XCR_ARGON_THEME_COMMIT"]},
        "luci-app-argon-config": {"commit": env["XCR_ARGON_CONFIG_COMMIT"]},
    },
    "config_sha256": env["XCR_CONFIG_SHA"],
    "artifacts": artifacts,
    "notes": notes,
}

with open(os.path.join(out, env["XCR_PREFIX"] + "-" + env["XCR_REV"] + "-manifest.json"), "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2)
    handle.write("\n")

lines = [
    "%s - board revision %s" % (manifest["project"], manifest["board_revision"]),
    "=" * 72,
    "project version : %s" % manifest["project_version"],
    "built (UTC)     : %s" % manifest["built_at_utc"],
    "build type      : %s" % manifest["build_type"],
    "source          : %s @ %s (%s)" % (manifest["source"]["repository"], manifest["source"]["commit"],
                                        "pinned" if manifest["source"]["pinned"] else "UNPINNED OVERRIDE"),
    "openwrt base    : %s (upstream CI tag %s)" % (manifest["source"]["openwrt_version"], manifest["source"]["upstream_ci_release_tag"]),
    "target / device : %s/%s  %s" % (manifest["target"]["target"], manifest["target"]["subtarget"], manifest["target"]["device_profile"]),
    "Wi-Fi board id  : %s (wl_pa_type=%s)" % (manifest["board"]["expected_ath11k_board_id"], manifest["board"]["expected_wl_pa_type"]),
    "config sha256   : %s" % (manifest["config_sha256"] or "n/a"),
    "",
    "feeds:",
]
for feed in feeds:
    lines.append("  %-10s %s @ %s" % (feed["name"], feed["url"], feed["commit"]))
lines.append("  argon      luci-theme-argon %s (%s), luci-app-argon-config %s" % (
    env["XCR_ARGON_THEME_TAG"], env["XCR_ARGON_THEME_COMMIT"][:12], env["XCR_ARGON_CONFIG_COMMIT"][:12]))
lines.append("")
lines.append("artifacts:")
for item in artifacts:
    lines.append("  %-9s %s  %d bytes" % (item["role"], item["file"], item["size_bytes"]))
    lines.append("            sha256 %s" % item["sha256"])
lines.append("")
lines.append("notes:")
for note in notes:
    lines.append("  - " + note)

with open(os.path.join(out, env["XCR_PREFIX"] + "-" + env["XCR_REV"] + "-manifest.txt"), "w", encoding="utf-8") as handle:
    handle.write("\n".join(lines) + "\n")
print("wrote the manifest (json and txt) in %s" % out)
PY
