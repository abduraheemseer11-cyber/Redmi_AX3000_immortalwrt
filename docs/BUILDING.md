# Building

## 1. What is built

`scripts/build.sh --revision M81|M79` runs five stages. The GitHub workflow calls them one by one so each has its own log section.

| Stage | Script | What happens |
| --- | --- | --- |
| `source` | `download-source.sh` | fetches the pinned upstream commit (shallow) into `build/openwrt`; refuses to continue if the checked-out commit differs |
| `configure` | `configure.sh` | `validate.sh --source` (device profile, image recipe, board-id mapping, ART handling) → target patches → feeds (pinned commits, GitHub mirrors) → Argon packages (pinned commits) → package patches → `files/` overlay + build info → `.config` → `make defconfig` → `validate.sh --post-config` |
| `download` | `build.sh` | `make download`, removes truncated downloads and retries |
| `compile` | `build.sh` | `make -jN`; on failure re-runs `make -j1 V=s` and shows the last 300 lines |
| `package` | `package-release.sh`, `generate-manifest.sh` | checks the UBI magic and size, copies the image to `release/<REV>/`, writes `.sha256`, `-manifest.json/.txt`, `-SHA256SUMS`, the final `.config` and `feeds.conf` |

Nothing in these scripts flashes a device.

## 2. Requirements

* Ubuntu 22.04 (what the workflow uses) or similar; the upstream project itself documents Ubuntu 20.04. 4 CPU cores, 8 GB RAM, **≥ 30 GB free disk**.
* Time: roughly 2–4 hours per revision on 4 cores (toolchain, kernel 5.15 and all packages are compiled from source). GitHub's free runners have 4 vCPUs for public repositories but only 2 for private ones — expect 4–6 hours there, close to the 350-minute job limit; use a larger runner through `BUILD_RUNNER` if needed.
* Packages:

```bash
sudo apt update
sudo apt install build-essential clang flex bison g++ gawk gcc-multilib g++-multilib gettext git \
  libncurses5-dev libssl-dev python3 python3-setuptools python3-distutils rsync swig unzip \
  zlib1g-dev file wget curl xz-utils patch
```

(`python3-distutils` does not exist on Ubuntu 24.04; `python3-setuptools` is enough there.) Do not build as root.

## 3. GitHub Actions

| Workflow | Trigger | Purpose |
| --- | --- | --- |
| `build-firmware.yml` | manual (`workflow_dispatch`), push to `main` (documentation-only pushes skipped), `workflow_call` | validate → plan matrix → build every selected revision in its own job |
| `validate-config.yml` | every push, pull request, manual | static checks, `--remote` pin check, upstream tree check — no compilation (a few minutes) |
| `release.yml` | tag `v*`, manual with a `tag` input | calls `build-firmware.yml` for both revisions, then creates a GitHub release with all files and a combined `SHA256SUMS` |

Manual run inputs: `board_revision` (`M81`, `M79`, `BOTH`), `build_type` (`factory`, `sysupgrade`, `both` — which labelled copies of the single UBI image
are packaged), `source_branch` and `source_commit` (optional upstream override, **unpinned**; the configure stage still re-verifies the tree and stops if the
device profile or the board-revision handling is missing).

Details worth knowing:

* Each revision is a separate matrix job with `fail-fast: false`; artifacts are `OpenWrt-Xiaomi-AX3000-CR8808-M81` and `…-M79`, logs are `build-logs-M81` / `-M79`.
* The runner is `ubuntu-22.04`. Set the repository variable `BUILD_RUNNER` (Settings → Variables) to use another label, for example a larger runner. Job limit: 350 minutes.
* Disk: the workflow deletes preinstalled toolchains (.NET, Android, GHC, CodeQL) first; the build uses `CONFIG_AUTOREMOVE`.
* Package sources are cached per revision with `actions/cache` (`build/dl-cache`, linked as `dl/`).
* Workflows run with `contents: read`; only the release job gets `contents: write`.
* Third-party actions are not used; the release is created with the preinstalled `gh` CLI.

## 4. Local build

```bash
make validate                # static checks
make build REV=M81           # = source + configure + download + compile + package
make build REV=M79
```

Or stage by stage (`TYPE=factory|sysupgrade|both`, `SRC=build/openwrt`, `JOBS=n`):

```bash
make source
make configure REV=M81
make download  REV=M81
make compile   REV=M81 JOBS=4
make release   REV=M81 TYPE=both
```

Both revisions can share one tree: configure → compile → package M81, then configure → compile → package M79 (the second configure rewrites `.config`, the compile is mostly incremental).
Results: `release/<REV>/`; logs: `logs/<REV>/` (`feeds-update.log`, `defconfig.log`, `config.final`, `diffconfig.final`, `download.log`, `build.log`, `openwrt-package-logs.tar.gz`).

## 5. Environment variables

| Variable | Effect |
| --- | --- |
| `SOURCE_BRANCH_OVERRIDE`, `SOURCE_COMMIT_OVERRIDE` | build an upstream branch tip / full 40-character commit instead of the pinned one (unpinned) |
| `DL_CACHE_DIR` | make `<tree>/dl` a symlink to this directory (CI download cache) |
| `JOBS`, `DL_JOBS` | compile / download parallelism |
| `BUILD_TYPE` | default for `--build-type` |

## 6. Patches

`patches/target/*.patch` (before feeds) and `patches/packages/*.patch` (after feeds and Argon) are applied with `patch -p1` in lexical order; `M81/` and `M79/`
sub-directories hold revision-specific patches. A patch that is already applied is detected; one that cannot apply stops the build. None is needed for the pinned commit.

## 7. Updating the pins

1. Edit `configs/common/source.env` (source commit, release tag, feed commits copied from the new tree's `feeds.conf.default`, Argon commits).
2. `make validate` and `make validate-remote` (all commits fetchable, tags match).
3. `make source SRC=…` into a fresh directory, `make validate-source`, then `make configure REV=M81` and `REV=M79`.
4. Full build, then a staged hardware test (install into the inactive slot first, see [RECOVERY.md](RECOVERY.md)).
5. Argon: stay on the 2.x line while the feeds are the 23.05-era LuCI; 3.x needs a newer LuCI and replaces `luci-app-argon-config`.

## 8. What was verified in this project, and what was not

Run for real: shell syntax and `shellcheck`, YAML parsing/`yamllint`, `validate.sh` in all four modes, `download-source.sh` (pinned fetch by commit),
`configure.sh` for M81 and M79 including `feeds update/install` from the pinned commits and `make defconfig`, the first-boot script under BusyBox `ash` with the real `uci`,
negative tests (a tampered board-id mapping and a simulated ART write are rejected), and the packaging scripts with a synthetic UBI-magic file.

Not run: `make download`, the compilation, the GitHub workflows themselves, and anything on hardware. Treat the first CI run as the final integration test.
