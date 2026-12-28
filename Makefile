# strix-amdgpu: the one installable package for the Radeon 890M (Strix Point)
# on FreeBSD 16-CURRENT. Works under bmake and GNU make.
REPO_PURPOSE = tool
CONFIGURE = none
VERSION = 2026.12.01
STRIX_URL = https://strix.invalid/amdgpu-strix
DESTDIR =
YES =
COMMIT =
JSON =
PREFLIGHT_ARGS =
BUILD = build
SH = sh
STAGE = $(BUILD)/stage/usr/local

.PHONY: products help purpose arch preflight install-deps build dist test manifest sign-index dcfpcheck install uninstall clean

help:
	@printf "%s\n" "purpose: $(REPO_PURPOSE)"
	@printf "%s\n" "Installs the amdgpu driver package for the Radeon 890M (Strix Point) in any machine that has it (Framework Laptop 16 is the first tested sample)."
	@printf "%s\n" ""
	@printf "%s\n" "  make preflight      what this checkout needs (JSON=1 for machines)"
	@printf "%s\n" "  make install-deps   install missing test tools (YES=1 skips the question)"
	@printf "%s\n" "  make arch           print the architecture in use (ARCH=amd64|arm64, default this machine)"
	@printf "%s\n" "  make build          assemble the real package tree and release directory in build/"
	@printf "%s\n" "  make test           run every positive and negative test as a normal user (mocks, no hardware); ARCH=amd64|arm64"
	@printf "%s\n" "  make install        install the package files (DESTDIR=dir stages a tree; YES=1)"
	@printf "%s\n" "  make uninstall      remove what install put in place"
	@printf "%s\n" "  make manifest COMMIT=SHA  regenerate firmware/devices.manifest from the real files at that linux-firmware revision"
	@printf "%s\n" "  make sign-index INDEX_DIR=dir   sign dir/index into dir/index.sig with the Strix signing key (through doas; the key never leaves its root-only store)"
	@printf "%s\n" "  make dcfpcheck OBJDIR=dir   check the built objects in dir for floating-point code entered outside DC_FP_START/DC_FP_END (JSON=1 for machines)"
	@printf "%s\n" "  make dist           the release directory in build/server (install.sh, package)"
	@printf "%s\n" "  make clean"

arch:
	@$(SH) tools/arch.sh "$(ARCH)"

purpose:
	@printf "%s\n" "$(REPO_PURPOSE)"

preflight:
	@$(SH) tools/preflight.sh --purpose "$(REPO_PURPOSE)" $(PREFLIGHT_ARGS) `[ -n "$(JSON)" ] && echo --json`

install-deps:
	@if command -v python3 >/dev/null 2>&1; then :; else \
	  if [ -z "$(YES)" ]; then printf "Install python3 with pkg? [y/N] "; read a; case $$a in y|Y) ;; *) printf "%s\n" "nothing installed; make test needs python3"; exit 1;; esac; fi; \
	  pkg install -y python3 || exit 1; fi
	@if command -v mandoc >/dev/null 2>&1; then printf "%s\n" "tools present"; else printf "%s\n" "mandoc is part of the FreeBSD base system; install the base set that holds it"; exit 1; fi

build:
	@a=`$(SH) tools/arch.sh "$(ARCH)"` || exit 1; $(SH) tools/build.sh "$(VERSION)" "$(BUILD)" "$(STRIX_URL)" "$$a:1600030:GENERIC"

dist: build

INDEX_DIR =
sign-index:
	@[ -n "$(INDEX_DIR)" ] || { printf "%s\n" "make sign-index needs INDEX_DIR=dir (the directory that holds the prebuilt index)"; exit 2; }
	@doas $(SH) tools/sign-index.sh "$(INDEX_DIR)"

OBJDIR ?=
JSON ?=
dcfpcheck:
	@[ -n "$$OBJDIR" ] || { printf "%s\n" "make dcfpcheck needs OBJDIR=dir (the directory that holds the built amdgpu objects)"; exit 2; }
	@python3 -I tools/dcfpcheck --audited tools/dcfp-audited.list $${JSON:+--json} -- "$$OBJDIR"

test:
	@a=`$(SH) tools/arch.sh "$(ARCH)"` || exit 1; MOCK=1 $(SH) tools/build.sh "$(VERSION)" "$(BUILD)/mock" "$(STRIX_URL)" "$$a:1600030:GENERIC" || exit 1; ARCH=$$a $(SH) tests/run.sh "$(BUILD)/mock"

install: build
	@if [ -z "$(DESTDIR)" ] && [ -z "$(YES)" ]; then printf "Install the strix-amdgpu files into the running system? [y/N] "; read a; case $$a in y|Y) ;; *) exit 1;; esac; fi; \
	STRIX_ROOT="$(DESTDIR)" $(SH) $(STAGE)/sbin/strix-amdgpu install --files-only

uninstall: build
	@if [ -z "$(DESTDIR)" ] && [ -z "$(YES)" ]; then printf "Remove strix-amdgpu from the running system? [y/N] "; read a; case $$a in y|Y) ;; *) exit 1;; esac; fi; \
	STRIX_ROOT="$(DESTDIR)" $(SH) $(STAGE)/sbin/strix-amdgpu uninstall

products:
	@$(SH) tools/register-products.sh firmware

manifest:
	@if [ -z "$(COMMIT)" ]; then echo "usage: make manifest COMMIT=<40 character linux-firmware revision>" >&2; exit 2; fi; tmp=`mktemp firmware/refresh.XXXXXX` || exit 1; trap 'rm -f "$$tmp"' EXIT; $(SH) tools/gen-manifest.sh --commit "$(COMMIT)" --out "$$tmp" && $(SH) tools/register-products.sh firmware "$$tmp"

clean:
	rm -rf $(BUILD)
