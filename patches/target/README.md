# Target patches

`*.patch` files in this directory are applied to the OpenWrt source tree by
`scripts/configure.sh` (strip level `-p1`, relative to the tree root) **before** the feeds
are installed. They are used for changes to `target/`, `include/`, `package/base-files`
and similar paths of the hzyitc tree.

Rules:

* `patches/target/*.patch` apply to every board revision.
* `patches/target/M81/*.patch` and `patches/target/M79/*.patch` apply to that revision only.
* Files are applied in lexical order, so use a numeric prefix (`010-fix-something.patch`).
* Application is idempotent: a patch that is already applied is detected and skipped;
  a patch that neither applies nor is already applied stops the build.

No patch is shipped for the pinned commit: the verification described in
`docs/HARDWARE.md` found nothing that has to change, and upstream's own CI builds that
exact commit. Never add a patch that touches the `0:ART` or `bdata` handling.
