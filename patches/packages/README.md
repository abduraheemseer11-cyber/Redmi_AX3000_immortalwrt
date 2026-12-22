# Package patches

`*.patch` files in this directory are applied by `scripts/configure.sh` **after** the
feeds have been installed and the Argon packages fetched, so they can change anything
below `feeds/`, `package/feeds/` and `package/` of the OpenWrt tree (strip level `-p1`).

The same layout rules as in `patches/target/README.md` apply:

* `patches/packages/*.patch` - every board revision
* `patches/packages/M81/*.patch`, `patches/packages/M79/*.patch` - one revision only
* lexical order, idempotent, a failing patch stops the build

No package patch is shipped for the pinned feeds and Argon commits.
