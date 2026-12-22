#!/usr/bin/env bash
# Validation for the Xiaomi AX3000 CR8808 firmware project.
#
#   --static                    repository checks: syntax, YAML, configs, first-boot defaults,
#                               flash-safety scan, unfinished-work scan    (default, no network)
#   --source DIR [--revision R] verify the upstream tree facts this project relies on
#   --post-config DIR --revision R   verify the .config that "make defconfig" produced
#   --remote                    check that every pinned commit can still be fetched
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
cd "$PROJECT_ROOT"

usage() {
    cat <<'EOF'
Usage: scripts/validate.sh [mode ...]

Modes (several may be combined; default is --static):
  --static                         repository checks, no network needed
  --source DIR [--revision REV]    check an OpenWrt source tree (both revisions unless --revision)
  --post-config DIR --revision REV check DIR/.config produced by "make defconfig"
  --remote                         check that all pinned upstream commits are still fetchable
  -h, --help                       show this help

Exit status 0 = every check passed, 1 = at least one check failed.
EOF
}

FAILURES=0
CHECKS=0

pass() { CHECKS=$((CHECKS + 1)); printf '  [ OK ] %s\n' "$*"; }
fail() {
    CHECKS=$((CHECKS + 1))
    FAILURES=$((FAILURES + 1))
    printf '  [FAIL] %s\n' "$*" >&2
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then printf '::error::%s\n' "$*"; fi
}
section() { printf '\n== %s ==\n' "$*"; }

# check "description" command args...   (output of the command is discarded)
check() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

# check_output "description" command args...   (output is shown when the command fails)
check_output() {
    local description="$1" out
    shift
    if out="$("$@" 2>&1)"; then
        pass "$description"
    else
        fail "$description"
        printf '%s\n' "$out" | sed 's/^/           /' >&2
    fi
}

matches() { [[ "$1" =~ $2 ]]; }
negate() { ! "$@"; }

# ------------------------------------------------------------------------------------------
# Helpers for the scans
# ------------------------------------------------------------------------------------------
code_lines() { grep -vE '^[[:space:]]*#' "$1" || true; }

md_code_blocks() {
    [[ -f "$1" ]] || return 0
    awk '/^```/ {inside = !inside; next} inside' "$1"
}

# Verbs that write, erase or format flash, and the names of the partitions that must never be touched.
DESTRUCTIVE_RE='(mtd[[:space:]]+(-[A-Za-z]+[[:space:]]+)*(write|erase|unlock|fixtrx)|flash_erase|flash_eraseall|flashcp|nandwrite|ubiformat|ubirmvol|ubimkvol|ubiupdatevol|ubirsvol|of=/dev/(mtd|mtdblock)|>[[:space:]]*/dev/(mtd|mtdblock))'
PROTECTED_RE='(0:ART|bdata|\bART\b|mtd17)'
FLASH_TOOLS_RE='(ubiformat|nandwrite|flash_erase|flash_eraseall|flashcp|fw_setenv|mtd[[:space:]]+(write|erase)|(^|[;&|[:space:]])sysupgrade[[:space:]]+(-[A-Za-z]|/))'
UNFINISHED_RE='\b(TO''DO|FIX''ME|TB''D|XX''X|PLACE''HOLDER|lorem i''psum)\b'

scan_protected_in_text() {   # stdin -> offending lines on stdout
    grep -E "$DESTRUCTIVE_RE" | grep -E "$PROTECTED_RE" || true
}

# ------------------------------------------------------------------------------------------
# --static
# ------------------------------------------------------------------------------------------
REQUIRED_FILES=(
    .github/workflows/build-firmware.yml .github/workflows/validate-config.yml .github/workflows/release.yml
    configs/common/packages.txt configs/common/firmware.config configs/common/source.env
    configs/M81/diffconfig configs/M81/board-settings/board.env
    configs/M79/diffconfig configs/M79/board-settings/board.env
    files/etc/uci-defaults/99-custom-defaults
    patches/target/README.md patches/packages/README.md
    scripts/build.sh scripts/configure.sh scripts/validate.sh scripts/download-source.sh
    scripts/generate-manifest.sh scripts/package-release.sh scripts/lib/common.sh
    docs/INSTALLATION.md docs/BUILDING.md docs/HARDWARE.md docs/RECOVERY.md docs/WIFI.md docs/TROUBLESHOOTING.md
    .gitignore .config.example Makefile README.md LICENSE VERSION
)

workflow_python() {
    python3 - <<'PY'
import glob
import sys

try:
    import yaml
except ImportError:
    print("PyYAML is not installed (pip install pyyaml)")
    sys.exit(2)

problems = []


def need(condition, message):
    if not condition:
        problems.append(message)


def load(path):
    with open(path, encoding="utf-8") as handle:
        return yaml.safe_load(handle)


def triggers(doc):
    # PyYAML follows YAML 1.1 and turns the bare key "on" into the boolean True
    return doc.get("on", doc.get(True)) or {}


files = sorted(glob.glob(".github/workflows/*.yml"))
need(len(files) == 3, "expected 3 workflow files, found %d" % len(files))
for path in files:
    try:
        doc = load(path)
    except yaml.YAMLError as exc:
        problems.append("%s: YAML error: %s" % (path, exc))
        continue
    if not isinstance(doc, dict):
        problems.append("%s: top level is not a mapping" % path)
        continue
    need("name" in doc, "%s: missing name" % path)
    need(bool(triggers(doc)), "%s: missing triggers" % path)
    jobs = doc.get("jobs") or {}
    need(bool(jobs), "%s: no jobs" % path)
    for job_id, job in jobs.items():
        need("runs-on" in job or "uses" in job, "%s: job %s has neither runs-on nor uses" % (path, job_id))
        for index, step in enumerate(job.get("steps") or []):
            need("uses" in step or "run" in step, "%s: job %s step %d has neither uses nor run" % (path, job_id, index + 1))
    with open(path, encoding="utf-8") as handle:
        need("ubuntu-20.04" not in handle.read(), "%s: ubuntu-20.04 runner images no longer exist" % path)

build = load(".github/workflows/build-firmware.yml")
trig = triggers(build)
inputs = (trig.get("workflow_dispatch") or {}).get("inputs") or {}
need(set((inputs.get("board_revision") or {}).get("options", [])) == {"M81", "M79", "BOTH"},
     "build-firmware.yml: board_revision options must be M81, M79 and BOTH")
need(set((inputs.get("build_type") or {}).get("options", [])) == {"factory", "sysupgrade", "both"},
     "build-firmware.yml: build_type options must be factory, sysupgrade and both")
need("source_branch" in inputs and "source_commit" in inputs,
     "build-firmware.yml: source_branch and source_commit inputs are required")
need("main" in ((trig.get("push") or {}).get("branches") or []), "build-firmware.yml: must build on push to main")
need("workflow_call" in trig, "build-firmware.yml: must be reusable (workflow_call) for release.yml")

release = load(".github/workflows/release.yml")
uses = [job.get("uses") for job in (release.get("jobs") or {}).values() if "uses" in job]
need("./.github/workflows/build-firmware.yml" in uses, "release.yml: must call build-firmware.yml")

check = load(".github/workflows/validate-config.yml")
need("pull_request" in triggers(check) or "push" in triggers(check), "validate-config.yml: needs a push or pull_request trigger")

if problems:
    print("\n".join(problems))
    sys.exit(1)
print("%d workflows parsed, structure OK" % len(files))
PY
}

firewall_python() {   # stdin: the firewall file written by 99-custom-defaults
    python3 -c '
import sys
blocks, cur = [], None
for raw in sys.stdin:
    line = raw.strip()
    if not line or line.startswith("#"):
        continue
    parts = line.split(None, 2)
    if parts[0] == "config":
        cur = {"type": parts[1], "opts": {}}
        blocks.append(cur)
    elif parts[0] == "option" and cur is not None:
        cur["opts"][parts[1]] = parts[2].strip("\x27\"")
problems = []
def need(cond, msg):
    if not cond:
        problems.append(msg)
types = [b["type"] for b in blocks]
need(types.count("defaults") == 1, "exactly one defaults section expected")
need(types.count("zone") == 2, "exactly two zones (lan, wan) expected")
need(types.count("rule") == 1, "exactly one rule (HTTP from LAN) expected, found %d" % types.count("rule"))
need(not any(t in ("redirect", "include", "nat", "ipset") for t in types), "no redirect/include/nat/ipset sections allowed")
zones = {b["opts"].get("name"): b["opts"] for b in blocks if b["type"] == "zone"}
dropish = ("DROP", "REJECT")
defaults = [b["opts"] for b in blocks if b["type"] == "defaults"][0] if "defaults" in types else {}
need(defaults.get("input") in dropish and defaults.get("forward") in dropish, "defaults: input and forward must be DROP or REJECT")
wan, lan = zones.get("wan", {}), zones.get("lan", {})
need(wan.get("input") in dropish, "wan zone: input must be DROP or REJECT")
need(wan.get("forward") in dropish, "wan zone: forward must be DROP or REJECT")
need(lan.get("input") in dropish, "lan zone: input must be DROP or REJECT (only the HTTP rule may open it)")
rules = [b["opts"] for b in blocks if b["type"] == "rule"]
if rules:
    r = rules[0]
    need(r.get("src") == "lan" and r.get("proto") == "tcp" and r.get("dest_port") == "80"
         and r.get("target") == "ACCEPT" and "dest" not in r,
         "the single rule must accept tcp/80 from lan to the router (no dest)")
fw = [(b["opts"].get("src"), b["opts"].get("dest")) for b in blocks if b["type"] == "forwarding"]
need(fw == [("lan", "wan")], "the only forwarding must be lan -> wan, found %s" % fw)
if problems:
    print("\n".join(problems))
    sys.exit(1)
print("firewall policy parsed: WAN closed, LAN -> router tcp/80 only, LAN -> WAN forwarding kept")
'
}

firewall_check() { printf '%s\n' "$1" | firewall_python; }

packages_python() {
    python3 - <<'PY'
import re
import sys

positive, negative, problems = [], [], []
with open("configs/common/packages.txt", encoding="utf-8") as handle:
    for number, raw in enumerate(handle, 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if not re.fullmatch(r"-?[A-Za-z0-9][A-Za-z0-9_.+-]*", line):
            problems.append("packages.txt line %d: invalid entry %r" % (number, line))
            continue
        (negative if line.startswith("-") else positive).append(line.lstrip("-"))

required = ["luci", "luci-theme-argon", "luci-app-argon-config", "kmod-ath11k", "kmod-ath11k-ahb", "kmod-ath11k-pci",
            "ath11k-firmware-ipq5018", "ath11k-firmware-qcn6122", "ipq-wifi-redmi_ax3000", "wireless-regdb",
            "kmod-qca-nss-dp", "swconfig", "uboot-envtools", "zram-swap"]
forbidden = ["luci-ssl", "uhttpd-mod-tls", "px5g-mbedtls"]
for name in required:
    if name not in positive:
        problems.append("required package missing: %s" % name)
for name in forbidden:
    if name not in negative:
        problems.append("package must be explicitly excluded: %s" % name)
for name in sorted(set(positive) & set(negative)):
    problems.append("package both selected and excluded: %s" % name)
if len(positive) != len(set(positive)):
    problems.append("duplicate package entries")
if problems:
    print("\n".join(problems))
    sys.exit(1)
print("%d selected, %d excluded" % (len(positive), len(negative)))
PY
}

validate_static() {
    local f rev u fw_body
    u="files/etc/uci-defaults/99-custom-defaults"

    section "Repository layout"
    for f in "${REQUIRED_FILES[@]}"; do check "present and non-empty: ${f}" test -s "$f"; done

    section "Shell syntax"
    for f in scripts/*.sh scripts/lib/*.sh; do check "bash -n ${f}" bash -n "$f"; done
    check "sh -n ${u}" sh -n "$u"
    if command -v shellcheck > /dev/null 2>&1; then
        check_output "shellcheck (errors) on scripts/" shellcheck -x -P SCRIPTDIR -S error scripts/*.sh scripts/lib/*.sh
        check_output "shellcheck (errors) on ${u}" shellcheck -s sh -S error "$u"
    else
        info "shellcheck not installed - lint step skipped"
    fi

    section "GitHub Actions workflows (YAML)"
    check_output "workflow YAML parses and has the required structure" workflow_python

    section "Pinned sources and build configuration"
    load_source_env
    check "SOURCE_COMMIT is a full SHA-1" matches "$SOURCE_COMMIT" '^[0-9a-f]{40}$'
    for f in FEED_PACKAGES_COMMIT FEED_LUCI_COMMIT FEED_ROUTING_COMMIT FEED_TELEPHONY_COMMIT ARGON_THEME_COMMIT ARGON_CONFIG_COMMIT; do
        check "${f} is a full SHA-1" matches "${!f}" '^[0-9a-f]{40}$'
    done
    check "target/subtarget/device are the verified ones" \
        matches "${TARGET}/${SUBTARGET}/${DEVICE_PROFILE}" '^ipq50xx/arm/redmi_ax3000$'
    check "UPSTREAM_IMAGE_NAME follows the OpenWrt naming scheme" \
        test "$UPSTREAM_IMAGE_NAME" = "openwrt-${TARGET}-${SUBTARGET}-${DEVICE_PROFILE}-squashfs-nand-factory.ubi"
    check "VERSION is a semantic version" matches "$(project_version)" '^[0-9]+\.[0-9]+\.[0-9]+$'
    check_output "packages.txt syntax and required/forbidden packages" packages_python
    check "firmware.config selects the SquashFS root filesystem" grep -Fxq 'CONFIG_TARGET_ROOTFS_SQUASHFS=y' configs/common/firmware.config
    for rev in M81 M79; do
        check "configs/${rev}/diffconfig selects ${TARGET}/${SUBTARGET}/${DEVICE_PROFILE}" \
            bash -c "grep -Fxq 'CONFIG_TARGET_${TARGET}=y' configs/${rev}/diffconfig && grep -Fxq 'CONFIG_TARGET_${TARGET}_${SUBTARGET}=y' configs/${rev}/diffconfig && grep -Fxq 'CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${DEVICE_PROFILE}=y' configs/${rev}/diffconfig"
        load_board_env "$rev"
        check "${rev}: board.env revision, PA type and board id are consistent" \
            bash -c "[[ '${BOARD_REVISION}' == '${rev}' && -n '${EXPECTED_PA_TYPE}' && '${EXPECTED_ATH11K_BOARD_ID}' =~ ^0x[0-9a-f]+\$ ]]"
    done
    load_board_env M81
    check "M81 expects wl_pa_type=epa -> 0x24" test "${EXPECTED_PA_TYPE}:${EXPECTED_ATH11K_BOARD_ID}" = "epa:0x24"
    load_board_env M79
    check "M79 expects wl_pa_type=ipa -> 0x10" test "${EXPECTED_PA_TYPE}:${EXPECTED_ATH11K_BOARD_ID}" = "ipa:0x10"
    check ".config.example selects the same device" grep -Fxq "CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${DEVICE_PROFILE}=y" .config.example

    section "First-boot defaults (${u})"
    gf() { grep -Fq -- "$1" "$u"; }
    gx() { grep -Eq -- "$1" "$u"; }
    check "LAN IP 192.168.1.20"                       gx "^LAN_IPADDR='192\\.168\\.1\\.20'\$"
    check "LAN netmask 255.255.255.0"                 gx "^LAN_NETMASK='255\\.255\\.255\\.0'\$"
    check "LAN is static and uses those values"       bash -c "grep -Fq \"uci set network.lan.proto='static'\" $u && grep -Fq 'uci set network.lan.ipaddr=\"\$LAN_IPADDR\"' $u && grep -Fq 'uci set network.lan.netmask=\"\$LAN_NETMASK\"' $u"
    check "IPv4 DHCP server disabled (ignore=1)"      gf "uci set dhcp.lan.ignore='1'"
    check "IPv4 DHCP mode disabled"                   gf "uci set dhcp.lan.dhcpv4='disabled'"
    check "DHCPv6 server disabled"                    gf "uci set dhcp.lan.dhcpv6='disabled'"
    check "IPv6 router advertisements disabled"       gf "uci set dhcp.lan.ra='disabled'"
    check "NDP disabled"                              gf "uci set dhcp.lan.ndp='disabled'"
    check "dnsmasq DNS listener off (port 0)"         gf "uci set dhcp.@dnsmasq[0].port='0'"
    check "service helper disables and stops"         bash -c "grep -Fq '\"/etc/init.d/\$1\" disable' $u && grep -Fq '\"/etc/init.d/\$1\" stop' $u"
    for f in odhcpd dnsmasq dropbear telnet; do
        check "service disabled and stopped: ${f}"    gx "^disable_service ${f}\$"
    done
    check "no service is ever enabled"                negate grep -Eq '/etc/init\.d/[^ ]+ +enable|svc.* enable|[[:space:]]enable[[:space:]]*(>|$)' "$u"
    check "uhttpd listens on 0.0.0.0:80"              gf "uci add_list uhttpd.main.listen_http='0.0.0.0:80'"
    check "uhttpd listens on [::]:80"                 gf "uci add_list uhttpd.main.listen_http='[::]:80'"
    check "HTTPS listeners removed"                   gf "uci -q delete uhttpd.main.listen_https"
    check "HTTPS redirect off"                        gf "uci set uhttpd.main.redirect_https='0'"
    check "no HTTPS listener or port 443 anywhere"    negate grep -Eq 'add_list uhttpd\.main\.listen_https|:443' "$u"
    check "Argon is the default LuCI theme"           gf "uci set luci.main.mediaurlbase='/luci-static/argon'"
    check "Wi-Fi country PA"                          gx "^WIFI_COUNTRY='PA'\$"
    check "2.4 GHz: AbduRaheem_2G, channel 6, HE20"   bash -c "grep -Fxq \"WIFI_2G_SSID='AbduRaheem_2G'\" $u && grep -Fxq \"WIFI_2G_CHANNEL='6'\" $u && grep -Fxq \"WIFI_2G_HTMODE='HE20'\" $u"
    check "5 GHz: AbduRaheem_5G, channel 36, HE40"    bash -c "grep -Fxq \"WIFI_5G_SSID='AbduRaheem_5G'\" $u && grep -Fxq \"WIFI_5G_CHANNEL='36'\" $u && grep -Fxq \"WIFI_5G_HTMODE='HE40'\" $u"
    check "radios enabled"                            gf "uci set wireless.\"\$radio\".disabled='0'"
    check "radios use the country code"               gf "uci set wireless.\"\$radio\".country=\"\$WIFI_COUNTRY\""
    check "maximum power: txpower option removed"     gf "uci -q delete wireless.\"\$radio\".txpower"
    check "no fixed txpower value is ever set"        negate grep -Eq "uci (-q )?set wireless[^ ]*\\.txpower" "$u"
    check "SSIDs are open (encryption none)"          gf "uci set wireless.\"\$1\".encryption='none'"
    check "SSIDs are visible (hidden 0)"              gf "uci set wireless.\"\$1\".hidden='0'"
    check "interfaces enabled"                        gf "uci set wireless.\"\$1\".disabled='0'"
    check "radio detection by band"                   bash -c "grep -Fq 'wifi_band_of' $u && grep -Fq 'band=\"\$(uci -q get wireless.\"\$1\".band)\"' $u"
    fw_body="$(sed -n "/<<'FWEOF'/,/^FWEOF\$/p" "$u" | sed '1d;$d')"
    check_output "firewall: WAN closed, LAN allowed to TCP 80 only" firewall_check "$fw_body"

    section "Flash safety (0:ART, bdata, bootloader environment)"
    local offenders="" file
    for file in scripts/*.sh scripts/lib/*.sh files/etc/uci-defaults/* .github/workflows/*.yml Makefile configs/common/* configs/M81/* configs/M79/*; do
        [[ -f "$file" && "$file" != "scripts/validate.sh" ]] || continue
        offenders+="$(code_lines "$file" | scan_protected_in_text | sed "s#^#${file}: #")"
    done
    for file in README.md README.ar.md docs/*.md patches/*/README.md; do
        [[ -f "$file" ]] || continue
        offenders+="$(md_code_blocks "$file" | scan_protected_in_text | sed "s#^#${file}: #")"
    done
    if [[ -z "$offenders" ]]; then pass "no destructive command touches 0:ART, bdata or mtd17 anywhere in the repository"; else fail "destructive command on a protected partition:"; printf '%s\n' "$offenders" >&2; fi
    offenders=""
    for file in scripts/*.sh scripts/lib/*.sh files/etc/uci-defaults/* .github/workflows/*.yml Makefile; do
        [[ -f "$file" && "$file" != "scripts/validate.sh" ]] || continue
        offenders+="$(code_lines "$file" | grep -E "$FLASH_TOOLS_RE" | sed "s#^#${file}: #" || true)"
    done
    if [[ -z "$offenders" ]]; then pass "scripts and workflows never flash, erase or sysupgrade anything"; else fail "flashing command found in build code:"; printf '%s\n' "$offenders" >&2; fi

    section "Content hygiene"
    local hits=""
    while IFS= read -r -d '' file; do
        hits+="$(grep -nEi "$UNFINISHED_RE" "$file" | sed "s#^#${file}:#" || true)"
    done < <(find . -type f \( -name '*.md' -o -name '*.sh' -o -name '*.yml' -o -name '*.env' -o -name '*.txt' -o -name '*.config' -o -name 'diffconfig' -o -name 'Makefile' -o -name '.config.example' -o -name '99-custom-defaults' \) \
        -not -path './build/*' -not -path './release/*' -not -path './logs/*' -not -path './.git/*' -print0)
    if [[ -z "$hits" ]]; then pass "no unfinished-work markers in any text file"; else fail "unfinished-work markers found:"; printf '%s\n' "$hits" >&2; fi
    check "README documents the port-80-only lockdown"          grep -Eqi 'only (tcp )?port 80|port 80 only|tcp 80' README.md
    check "README documents the static PC address 192.168.1.10" grep -Fq '192.168.1.10' README.md
    check "INSTALLATION explains 192.168.1.10 -> 192.168.1.20"  bash -c "grep -Fq '192.168.1.10' docs/INSTALLATION.md && grep -Fq '192.168.1.20' docs/INSTALLATION.md"
    check "HARDWARE covers M81 and M79"                         bash -c "grep -Fq 'M81' docs/HARDWARE.md && grep -Fq 'M79' docs/HARDWARE.md"
}

# ------------------------------------------------------------------------------------------
# --source DIR : facts about the upstream tree
# ------------------------------------------------------------------------------------------
check_board_mapping() {   # $1 = tree, $2 = revision
    local tree="$1" rev="$2" script dts
    load_board_env "$rev"
    script="${tree}/target/linux/${TARGET}/base-files/etc/hotplug.d/firmware/10-ath11k-board_id"
    dts="${tree}/target/linux/${TARGET}/dts/${DEVICE_DTS}.dts"
    check "${rev}: hotplug script maps wl_pa_type=${EXPECTED_PA_TYPE} to board id ${EXPECTED_ATH11K_BOARD_ID}" \
        grep -Eq "(^|[^a-z])${EXPECTED_PA_TYPE}([^a-z]|\$).*set_board_id[[:space:]]+${EXPECTED_ATH11K_BOARD_ID}" "$script"
    check "${rev}: device tree documents board id ${EXPECTED_ATH11K_BOARD_ID}" \
        grep -Eq "${rev}:[[:space:]]*${EXPECTED_ATH11K_BOARD_ID}" "$dts"
    check "${rev}: image recipe lists the \"(${rev} version)\" variant" \
        grep -Fq "(${rev} version)" "${tree}/target/linux/${TARGET}/image/Makefile"
}

validate_source() {
    local tree="$1" rev="${2:-}" tl mk block ha head
    load_source_env
    [[ -d "$tree/target/linux" ]] || die "${tree} is not an OpenWrt source tree"
    tl="${tree}/target/linux/${TARGET}"
    mk="${tl}/image/Makefile"

    section "Upstream tree: ${tree}"
    check "target ${TARGET} exists"                          test -f "${tl}/Makefile"
    check "subtarget ${SUBTARGET} exists"                    test -f "${tl}/${SUBTARGET}/target.mk"
    check "device profile Device/${DEVICE_PROFILE} is defined" grep -Fxq "define Device/${DEVICE_PROFILE}" "$mk"
    check "device profile is registered in TARGET_DEVICES"   grep -Fxq "TARGET_DEVICES += ${DEVICE_PROFILE}" "$mk"
    block="$(awk -v name="define Device/${DEVICE_PROFILE}" '$0 == name {f = 1} f {print} f && /^endef/ {exit}' "$mk")"
    check "only the nand-factory.ubi image is produced (no sysupgrade.bin)" grep -Eq '^[[:space:]]*IMAGES[[:space:]]*:=[[:space:]]*nand-factory\.ubi[[:space:]]*$' <<< "$block"
    check "NAND geometry: 2048-byte pages"                   grep -Eq '^[[:space:]]*PAGESIZE[[:space:]]*:=[[:space:]]*2048[[:space:]]*$' <<< "$block"
    check "NAND geometry: 128 KiB erase blocks"              grep -Eq '^[[:space:]]*BLOCKSIZE[[:space:]]*:=[[:space:]]*128k[[:space:]]*$' <<< "$block"
    check "SoC is ipq5000"                                   grep -Eq '^[[:space:]]*SOC[[:space:]]*:=[[:space:]]*ipq5000[[:space:]]*$' <<< "$block"
    check "device packages: ath11k-firmware-ipq5018"         grep -Fq 'ath11k-firmware-ipq5018' <<< "$block"
    check "device packages: ath11k-firmware-qcn6122"         grep -Fq 'ath11k-firmware-qcn6122' <<< "$block"
    check "device packages: ipq-wifi-redmi_ax3000"           grep -Fq 'ipq-wifi-redmi_ax3000' <<< "$block"
    check "device tree ${DEVICE_DTS}.dts exists"             test -f "${tl}/dts/${DEVICE_DTS}.dts"
    check "device tree compatible is ${DEVICE_BOARD_NAME}"   grep -Fq "compatible = \"${DEVICE_BOARD_NAME}\"" "${tl}/dts/${DEVICE_DTS}.dts"
    check "sysupgrade script handles ${DEVICE_BOARD_NAME}"   grep -Fq "${DEVICE_BOARD_NAME}" "${tl}/base-files/lib/upgrade/platform.sh"
    check "dual-boot upgrade helper present"                 test -f "${tl}/base-files/lib/upgrade/mi_dualboot.sh"
    check "target default packages include kmod-ath11k-ahb and kmod-ath11k-pci" \
        bash -c "grep -Fq 'kmod-ath11k-ahb' '${tl}/Makefile' && grep -Fq 'kmod-ath11k-pci' '${tl}/Makefile'"
    check "ath11k-firmware package set 'qcn6122' exists"     grep -Fq 'qcn6122' "${tree}/package/firmware/ath11k-firmware/Makefile"
    check "board data package ipq-wifi-redmi_ax3000 exists"  grep -Fq 'redmi_ax3000' "${tree}/package/firmware/ipq-wifi/Makefile"
    check "zram-swap package exists in the tree"             test -f "${tree}/package/system/zram-swap/Makefile"
    check "wireless-regdb package exists in the tree"        test -d "${tree}/package/firmware/wireless-regdb"

    section "Board revision handling"
    if [[ -n "$rev" ]]; then
        check_board_mapping "$tree" "$rev"
    else
        check_board_mapping "$tree" M81
        check_board_mapping "$tree" M79
    fi

    section "Calibration data and factory partitions are never written by the tree"
    ha="${tl}/base-files"
    check "0:ART is only read: every reference is a caldata_extract call" \
        bash -c "! grep -rhE '0:ART' '${ha}' | grep -v 'caldata_extract'"
    check "bdata is never referenced by the tree's base-files" \
        bash -c "! grep -rqE 'bdata' '${ha}'"
    check "no write/erase command touches ART/bdata in the tree's base-files" \
        bash -c "! grep -rhE '${DESTRUCTIVE_RE}' '${ha}' | grep -E '${PROTECTED_RE}'"

    section "Feed pins"
    head="$(git -C "$tree" rev-parse HEAD 2> /dev/null || true)"
    local name var url
    for name in packages luci routing telephony; do
        var="FEED_$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')_COMMIT"
        if [[ "$head" == "$SOURCE_COMMIT" ]]; then
            check "feeds.conf.default pins ${name} at ${!var:0:12}" grep -Eq "^src-git ${name} [^ ]+\\^${!var}\$" "${tree}/feeds.conf.default"
        else
            url="$(grep -E "^src-git ${name} " "${tree}/feeds.conf.default" | head -n 1 || true)"
            info "unpinned tree: ${name} feed line is '${url:-missing}'"
        fi
    done
    if [[ -f "${tree}/version" ]]; then
        if [[ "$(tr -d '[:space:]' < "${tree}/version")" == "$SOURCE_OPENWRT_VERSION" ]]; then
            pass "tree version is ${SOURCE_OPENWRT_VERSION}"
        else
            info "tree version is $(tr -d '[:space:]' < "${tree}/version") (verified: ${SOURCE_OPENWRT_VERSION})"
        fi
    fi
}

# ------------------------------------------------------------------------------------------
# --post-config DIR : the result of "make defconfig"
# ------------------------------------------------------------------------------------------
validate_post_config() {
    local tree="$1" rev="$2" cfg line pkg
    load_source_env
    load_board_env "$rev"
    cfg="${tree}/.config"
    section "Resolved .config (${rev})"
    check ".config exists" test -s "$cfg"
    check "target ${TARGET} selected"          grep -Fxq "CONFIG_TARGET_${TARGET}=y" "$cfg"
    check "subtarget ${SUBTARGET} selected"    grep -Fxq "CONFIG_TARGET_${TARGET}_${SUBTARGET}=y" "$cfg"
    check "device ${DEVICE_PROFILE} selected"  grep -Fxq "CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_${DEVICE_PROFILE}=y" "$cfg"
    check "only one device profile is selected" test "$(grep -cE "^CONFIG_TARGET_${TARGET}_${SUBTARGET}_DEVICE_[A-Za-z0-9_]+=y\$" "$cfg")" = 1
    check "SquashFS root filesystem selected"  grep -Fxq 'CONFIG_TARGET_ROOTFS_SQUASHFS=y' "$cfg"
    check "build hygiene options survived defconfig (AUTOREMOVE, BUILD_LOG)" \
        bash -c "grep -Fxq 'CONFIG_AUTOREMOVE=y' '${cfg}' && grep -Fxq 'CONFIG_BUILD_LOG=y' '${cfg}'"
    check "no SDK / ImageBuilder / toolchain archive is built" \
        bash -c "! grep -Eq '^CONFIG_(SDK|IB|MAKE_TOOLCHAIN)=y' '${cfg}'"

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        line="${line//[[:space:]]/}"
        [[ -n "$line" ]] || continue
        if [[ "$line" == -* ]]; then
            pkg="${line#-}"
            check "excluded package is absent: ${pkg}" negate grep -Eq "^CONFIG_PACKAGE_${pkg}=[ym]\$" "$cfg"
        else
            check "selected package is built in: ${line}" grep -Fxq "CONFIG_PACKAGE_${line}=y" "$cfg"
        fi
    done < configs/common/packages.txt

    for pkg in uhttpd-mod-tls luci-ssl luci-ssl-openssl luci-ssl-nginx px5g-mbedtls px5g-wolfssl px5g-standalone nginx-ssl lighttpd-mod-openssl; do
        check "no HTTPS server component: ${pkg}" negate grep -Eq "^CONFIG_PACKAGE_${pkg}=[ym]\$" "$cfg"
    done
    for pkg in dropbear dnsmasq odhcpd-ipv6only; do
        if grep -Fxq "CONFIG_PACKAGE_${pkg}=y" "$cfg"; then
            info "${pkg} is installed but disabled at first boot by 99-custom-defaults"
        else
            info "${pkg} is not part of this image"
        fi
    done
    info "TLS/crypto libraries that ARE selected (client side or wpad only, none of them listens): $(grep -E '^CONFIG_PACKAGE_(libustream|libwolfssl|libmbedtls|wpad|px5g|uhttpd-mod-tls|libopenssl)[A-Za-z0-9_.+-]*=y' "$cfg" | sed -E 's/^CONFIG_PACKAGE_//; s/=y$//' | tr '\n' ' ')"
}

# ------------------------------------------------------------------------------------------
# --remote : every pin must still be fetchable
# ------------------------------------------------------------------------------------------
commit_fetchable() {   # $1 = repository URL, $2 = commit
    local dir
    dir="$(mktemp -d)"
    if git -C "$dir" init -q && git -C "$dir" remote add origin "$1" && git -C "$dir" fetch -q --depth 1 origin "$2"; then
        rm -rf "$dir"
        return 0
    fi
    rm -rf "$dir"
    return 1
}

tag_points_to() {   # $1 = repository URL, $2 = tag, $3 = commit
    git ls-remote "$1" "refs/tags/$2" "refs/tags/$2^{}" | cut -f1 | grep -Fxq "$3"
}

validate_remote() {
    load_source_env
    require_cmd git
    section "Pinned upstream commits are still fetchable"
    check "hzyitc source @ ${SOURCE_COMMIT:0:12}"          commit_fetchable "$SOURCE_REPO" "$SOURCE_COMMIT"
    check "upstream CI tag points at the pinned commit"    tag_points_to "$SOURCE_REPO" "$SOURCE_RELEASE_TAG" "$SOURCE_COMMIT"
    check "packages feed @ ${FEED_PACKAGES_COMMIT:0:12}"   commit_fetchable "$FEED_PACKAGES_URL" "$FEED_PACKAGES_COMMIT"
    check "luci feed @ ${FEED_LUCI_COMMIT:0:12}"           commit_fetchable "$FEED_LUCI_URL" "$FEED_LUCI_COMMIT"
    check "routing feed @ ${FEED_ROUTING_COMMIT:0:12}"     commit_fetchable "$FEED_ROUTING_URL" "$FEED_ROUTING_COMMIT"
    check "telephony feed @ ${FEED_TELEPHONY_COMMIT:0:12}" commit_fetchable "$FEED_TELEPHONY_URL" "$FEED_TELEPHONY_COMMIT"
    check "luci-theme-argon @ ${ARGON_THEME_COMMIT:0:12}"  commit_fetchable "$ARGON_THEME_URL" "$ARGON_THEME_COMMIT"
    check "luci-theme-argon tag ${ARGON_THEME_TAG} points at the pinned commit" tag_points_to "$ARGON_THEME_URL" "$ARGON_THEME_TAG" "$ARGON_THEME_COMMIT"
    check "luci-app-argon-config @ ${ARGON_CONFIG_COMMIT:0:12}" commit_fetchable "$ARGON_CONFIG_URL" "$ARGON_CONFIG_COMMIT"
}

# ------------------------------------------------------------------------------------------
# main
# ------------------------------------------------------------------------------------------
do_static=0
source_dir=""
post_dir=""
do_remote=0
revision=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --static) do_static=1; shift ;;
        --source) source_dir="${2:?--source needs a directory}"; shift 2 ;;
        --post-config) post_dir="${2:?--post-config needs a directory}"; shift 2 ;;
        --remote) do_remote=1; shift ;;
        --revision) revision="${2:?--revision needs a value}"; shift 2 ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

if (( do_static == 0 )) && [[ -z "$source_dir" && -z "$post_dir" ]] && (( do_remote == 0 )); then
    do_static=1
fi
if [[ -n "$revision" ]]; then
    case "$revision" in M81 | M79) ;; *) die "--revision must be M81 or M79" ;; esac
fi
if [[ -n "$post_dir" && -z "$revision" ]]; then
    die "--post-config needs --revision"
fi

if (( do_static )); then validate_static; fi
if [[ -n "$source_dir" ]]; then validate_source "$source_dir" "$revision"; fi
if [[ -n "$post_dir" ]]; then validate_post_config "$post_dir" "$revision"; fi
if (( do_remote )); then validate_remote; fi

printf '\n%d checks, %d failed\n' "$CHECKS" "$FAILURES"
if (( FAILURES > 0 )); then
    exit 1
fi
printf 'VALIDATION PASSED\n'
