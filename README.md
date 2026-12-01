# amdgpu-strix

The amdgpu display driver package for the Radeon 890M (Strix Point, Ryzen AI 9 HX 370) in the
Framework Laptop 16, on FreeBSD 16-CURRENT. One package, no base kernel change: amdgpu is a
separate kernel module on the stock LinuxKPI.

Version 2026.12.01 (date based).

**State today: everything below works, but the hardware-facing pieces are mocks.** The module
it installs is a placeholder (it is not a loadable driver), nothing is `kldload`ed, and the
firmware comes from stand-in files. Real providers plug in behind the same interfaces later.
The installer, the checks, the hooks and the tests are real.

## Install from a live disk

Boot the FreeBSD 16-CURRENT live disk on the laptop, become root, and run:

    fetch -qo - URL/install.sh | sh

`URL` is where the release directory is served (`https://` or `file://`). Try it without
changing anything first:

    fetch -qo - URL/install.sh | sh -s -- --dry-run

Remove everything it put in place:

    fetch -qo - URL/install.sh | sh -s -- --uninstall

Without a network, copy the release directory to a disk and run it with
`STRIX_URL=file:///path/to/release sh /path/to/release/install.sh`.

Trust: the package size and sha256 are written into `install.sh`, so the one-liner is as trustworthy as
the https connection that served `install.sh`. For a stronger check, publish the sha256 of `install.sh`
out of band and compare it before running (`fetch -qo install.sh URL/install.sh; sha256 install.sh; sh install.sh`).

What it does:

1. Resolves the GPU from the live PCI list against the supported-device table (a family base plus a per-chip entry with IDs, expected IP blocks and firmware set). The Radeon 890M is the product target; anything else stops with one line and changes nothing.
2. Downloads the package, checks its size and sha256 (both are written into `install.sh`),
   refuses archives with odd names, links or devices, and unpacks it.
3. Matches the module to the running kernel exactly. CURRENT has no stable kernel interface,
   so the key is architecture, `uname -K` and the kernel ident. A prebuilt module is used if one
   matches exactly; otherwise it is built from the source archive.
4. Fetches the firmware files named in the manifest, checks each size and sha256, and only then
   puts them in `/boot/firmware/amdgpu`. Firmware is never in the package or the repository.
5. Installs the tool, a devd rule and an rc script. All of it is one transaction: if any step
   fails, every change is undone and the one next step is printed.

It is safe to run again. If everything is in place and matches, it says so and does nothing.

### Testing on another machine

The RX 7600 (Navi 33) is a test target, accepted only with `--test-device`, and the tool says plainly that it is
not the product target:

    fetch -qo - URL/install.sh | sh -s -- --test-device

The same install, kernel-match, firmware-verify and load paths run; only the chip entry differs.

## After install

    strix-amdgpu status           # what is installed and whether it is healthy (--json for tools)
    strix-amdgpu load             # check the module and every firmware file, then load amdgpu
    strix-amdgpu firmware         # fetch or repair the firmware
    strix-amdgpu firmware --from-dir DIR   # no network: use files you copied over
    strix-amdgpu uninstall

amdgpu is not in `kld_list`. At boot the rc script re-checks every firmware file against the
manifest (fetching what is missing once the network is up) and loads the driver only if all
pass. If the panel would stay dark the reason and the way out are printed on the console.

If the kernel is updated, the installed module no longer matches: `load` refuses and tells you
to run the installer again.

## Layout

| Path | What is in it |
|---|---|
| `install.sh` | the one-line installer served with each release |
| `tools/` | the `strix-amdgpu` tool and its providers, the release builder, preflight, and the checking helpers (symbol and object checks for a built module, build-log summaries, delta scans); see `tools/README.md` |
| `overlay/` | drm-kmod port patches (the pin bump to `drm_v6.12.110_2`) and how to apply them |
| `firmware/` | the device and firmware manifest (hashes only; firmware itself is never stored here) |
| `devd/`, `rc.d/` | the devd rule and the rc script the installer puts in place |
| `man/` | `strix-amdgpu(8)` |
| `tests/` | positive and negative tests for every tool; `make test` runs them all |
| `docs/` | the plan, the power-save design and test matrix, the base update, the backport list, the licence audit and the build evidence; indexed in `docs/README.md` |

## From a checkout

    make help
    make test                          # every positive and negative test (package and tools), on mocks, no hardware
    make build                         # package tree in build/stage, a mock release in build/server
    make install DESTDIR=/some/dir     # stage the package files into a tree
    make install YES=1                 # install the package files into this system

`make test` needs python3, mandoc, `cc` and `nm`; `make preflight` says what is missing and
`make install-deps` installs it.

## Trying it without the laptop

The tests drive everything from saved `pciconf -lv` output and kernel fixtures
(`tests/fixtures`). To run the installer against the mock release on any 16-CURRENT machine:

    make build
    STRIX_ROOT=/some/scratch STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=tests/fixtures/pci-strix.txt \
    STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$PWD/build/server \
    sh build/server/install.sh --dry-run

## Build and test matrix

`make test ARCH=amd64|arm64` runs the same suite for either architecture (`ARCH` may also be
set in the environment; it defaults to this machine, and `make arch` prints the one in use; it picks the kernel fixtures and the mock prebuilt module, so it is one parameter,
never a separate target). The package is shell and data, so the same tree builds on both.

| Arch | Where | Command | Status |
|---|---|---|---|
| arm64 | the arm64 host, locally | `make test ARCH=arm64` | passes (bmake and GNU make) |
| amd64 | fleet amd64 builder, from Jenkins | `make test ARCH=amd64` | passes locally on the mock fixtures; the builder run is not done yet |

Jenkins job step for both architectures (one job, an `ARCH` parameter):

    make preflight && make test ARCH="$ARCH" YES=1

See `man strix-amdgpu` for every command, setting and exit status.
