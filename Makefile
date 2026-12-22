# Convenience wrapper around the scripts in scripts/. Nothing here ever flashes a device.
#
#   make validate                      static checks (no network)
#   make validate-remote               pinned upstream commits are still fetchable
#   make build REV=M81                 fetch source, configure, download, compile, package
#   make release REV=M79 TYPE=factory  only package an already built tree
#
# Variables: REV=M81|M79, TYPE=factory|sysupgrade|both, SRC=build/openwrt, JOBS=<cpus>

SHELL := /bin/bash
REV   ?= M81
TYPE  ?= both
SRC   ?= build/openwrt
JOBS  ?= $(shell nproc)

.PHONY: help validate validate-remote validate-source source configure download compile release build clean distclean

help:
	echo "Xiaomi AX3000 CR8808 firmware project"
	echo
	echo "  make validate          static checks (shell syntax, YAML, configs, first-boot defaults, flash safety)"
	echo "  make validate-remote   check that every pinned upstream commit can still be fetched"
	echo "  make validate-source   verify the device profile / board-revision handling in $(SRC)"
	echo "  make source            fetch the pinned OpenWrt source into $(SRC)"
	echo "  make configure REV=..  feeds, Argon theme, defaults overlay, defconfig, checks"
	echo "  make download REV=..   download package sources"
	echo "  make compile REV=..    compile the firmware"
	echo "  make release REV=..    collect images, checksums and manifest into release/<REV>/"
	echo "  make build REV=..      all of the above in one go"
	echo "  make clean             remove release/ and logs/"
	echo "  make distclean         also remove the OpenWrt tree in build/"
	echo
	echo "  REV=M81|M79  TYPE=factory|sysupgrade|both  SRC=$(SRC)  JOBS=$(JOBS)"

validate:
	./scripts/validate.sh --static

validate-remote:
	./scripts/validate.sh --remote

validate-source:
	./scripts/validate.sh --source "$(SRC)"

source:
	./scripts/build.sh --revision "$(REV)" --stage source --source-dir "$(SRC)"

configure:
	./scripts/build.sh --revision "$(REV)" --stage configure --build-type "$(TYPE)" --source-dir "$(SRC)"

download:
	./scripts/build.sh --revision "$(REV)" --stage download --source-dir "$(SRC)"

compile:
	./scripts/build.sh --revision "$(REV)" --stage compile --source-dir "$(SRC)" --jobs "$(JOBS)"

release:
	./scripts/build.sh --revision "$(REV)" --stage package --build-type "$(TYPE)" --source-dir "$(SRC)"

build:
	./scripts/build.sh --revision "$(REV)" --stage all --build-type "$(TYPE)" --source-dir "$(SRC)" --jobs "$(JOBS)"

clean:
	rm -rf release logs

distclean: clean
	rm -rf build
