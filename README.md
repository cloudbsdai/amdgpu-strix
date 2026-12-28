# amdgpu-strix

The amdgpu display driver package for the Radeon 890M (Strix Point, Ryzen AI 9 HX 370) in
any machine that has it (the Framework Laptop 16 is the first tested sample), on FreeBSD 16-CURRENT. One package, no base kernel change: amdgpu is a
separate kernel module on the stock LinuxKPI.

Version 2026.12.01 (date based).

**State today: a pre-release.** The installer, the module build, the firmware fetch, the loader, the
panel check, the hooks and the tests are written, and tested on fakes. A real module build against a
real kernel has been run; loading it on the laptop and on the test host has not been done yet, so treat
first light as an experiment: every failure prints one message and the one-line way back. The mock
release the tests use (placeholder module, stand-in firmware) is not shipped.

## Install from a live disk

Firmware commands and boot hooks require Python 3.9 or newer.
Run `pkg install -y python3` or approve the installer prompt.
For unattended setup pass `--yes` to install.sh or `strix-amdgpu install`.
Dry runs and boot hooks never install packages. Uninstall needs no Python.
For a full alternate-root installation, setup checks the target python3
link and its interpreter package with `pkg -r` as well as the host Python.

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
   so the key is architecture, `uname -K` and the kernel ident. A published prebuilt archive for
   exactly that kernel is used if there is one (sha256 checked, and its index signature verified; a bad or missing signature stops the run, and the package ships the public key it is checked with (`make sign-index INDEX_DIR=dir` signs a published index with the private key through `doas`; the shipped key's SHA-256 fingerprint, over the DER public key, is `510291ea874f22ed0cf01d91a8f45caa988a96cd16a4e59a8e9cea7859f726c3`; see the PUBLISHING A PREBUILT INDEX section of strix-amdgpu(8)); the failure and unsigned-index policy is in strix-amdgpu(8)); if no prebuilt archive matches, amdgpu.ko, drm.ko, ttm.ko
   and dmabuf.ko are built with the base compiler and LLD from the pinned drm-kmod source, with the
   overlay patches, against kernel source of the same version (`/usr/src` if it matches, else the
   source archive the release offers). Without a network or a matching source it stops and says what to do.
4. Fetches the firmware files named in the manifest from the pinned upstream linux-firmware
   revision, checks each size and sha256, and only then puts them in `/boot/firmware/amdgpu`.
   Firmware is never in the package or the repository.
5. Writes the first-light loader settings (display idle power states and panel self refresh off) to
   `/boot/loader.conf.d/strix-amdgpu.conf`; every value is checked against a table of accepted values.
6. Installs the tool, a devd rule and an rc script. All of it is one transaction: if any step
   fails, every change is undone and the one next step is printed.

It is safe to run again. If everything is in place and matches, it says so and does nothing.

### Testing on another machine

The RX 7600 (Navi 33) and RX 9060 XT (Navi 44) are test targets accepted only with
`--test-device`. See the [protected first-load plan](docs/test-boot-navi44.md) for the RX 9060 XT.

    fetch -qo - URL/install.sh | sh -s -- --test-device

The same install, kernel-match, firmware-verify and load paths run; only the chip entry differs.

To try the package on a machine you cannot afford to lose, use the separate `testboot` kit (cloudbsdai/testboot): its `strix`
payload installs this package with `--test-device` into a throwaway boot environment, loads it once, records the result and
returns to a safe boot environment by itself. The kit is not part of this repository.

## After install

    strix-amdgpu status           # what is installed and whether it is healthy (--json for tools)
    strix-amdgpu build --out DIR  # only build or fetch the modules for this kernel, install nothing
    strix-amdgpu tunables         # the loader settings, what each accepts, the value chosen (refused when no GPU or table row matches)
    strix-amdgpu load             # check the module and every firmware file, then load amdgpu and check the panel
    strix-amdgpu load --dry-run   # the same checks and the load plan; nothing is loaded
    strix-amdgpu firmware         # fetch or repair the firmware
    strix-amdgpu firmware --from-dir DIR   # no network: use files you copied over
    strix-amdgpu uninstall

amdgpu is not in `kld_list`. At boot the rc script runs `strix-amdgpu attach`: `gpufw` re-checks every
firmware file of the card (fetching what is wrong once the network is up) and the driver loads only if all
pass (see "What happens when a card is installed"). A connected built-in panel (an eDP or LVDS connector) counts as lit only when the driver attached and
the backlight reads above zero. A connected external connector (HDMI or DisplayPort on a discrete card, or on a
laptop whose own panel is off) has no backlight: it is lit when amdgpu took the console on a frame buffer with a
mode, and dark when it is connected and nothing is driven on it. The kernel messages name no connector for a mode
set, so several connected connectors share it and are reported `driven-shared`. When the sysctl tree lists
connectors and all of them are external and disconnected the result is `nodisplay`, which is not a failure of the
driver and leaves no boot guard; no connector listed at all, or a built-in connector that is not connected, is
dark as before. Each connector is reported with its own status in `panel.evidence`. A connector that comes up late is waited for (`STRIX_PANEL_CONNECTOR_WAIT`, 0 to 300 seconds, default 30). If the panel would stay dark the reason and the way out are printed
on the console, and an unreadable kernel message buffer is reported as unknown, never as dark.

The boot guard: before it loads amdgpu the tool records `/var/db/strix-amdgpu/boot-guard`. A lit panel
removes it. If the load failed, the panel was dark or could not be confirmed, or the machine hung
during the load, the file stays, and the next boot does not load amdgpu: it prints why on the
console and says how to retry with `strix-amdgpu load`. A plain `load` is the retry; once the
panel is lit the next boot loads the driver again.

The module build is reproducible: build paths are mapped to fixed names, so two builds of the same sources give the same sha256.

If the kernel is updated, the installed module no longer matches: `load` refuses and tells you
to run the installer again.

## gpufw: the firmware fetcher

`tools/gpufw` fetches, verifies and installs the firmware named by a sha256-pinned manifest
(`firmware/gpufw-manifest.json`, written from `firmware/devices.manifest` by `gpufw --manifest-version V --vendor amd --package strix-amdgpu --install-dir amdgpu convert firmware/devices.manifest`, as the build does; never
typed by hand). The firmware is never in this repository or the package: each file is downloaded,
checked against its pinned size and hash, and moved into `/boot/firmware/amdgpu` with one rename, so
a refused file leaves nothing behind and a second run changes nothing.

    gpufw --id 1002:150e -n fetch        # resolve the Strix set, change nothing
    doas gpufw --id 1002:150e fetch      # fetch, verify, install
    gpufw --id 1002:150e verify --json   # check what is installed
    gpufw fetch --jsonl                  # one line per file, then a summary

Every failure has a named reason (`bad-sha256`, `truncated`, `oversize`, `fetch-failed`,
`source-missing`, `write-failed`, `bad-manifest`, `no-manifest`, `no-set`, `symlink`, `bad-config`, `fetch-disabled`, `locked`; `verify` also says `missing` and `optional-absent`); the exit status is 0 done, 1 a file or the manifest
failed its check, 2 wrong use, 3 the firmware could not be had, 4 another run holds the lock (a second run waits up to 60 seconds for it, then says so). A fetch stops at the first network failure; the files after it are marked not tried (`"tried": false`, "not tried" in the text). On the boot and devd paths no new file is started after 300 seconds in all (the transfer in progress finishes); an install and `strix-amdgpu firmware` keep what they fetched in a private staging directory and finish over several runs, with the limit applying to 300 seconds without a file placed. After one IPv6 timeout the rest of the fetch asks for IPv4.
On a very slow link (about 60 seconds a file) the boot path places only some files per boot (5 of 14), so a card on such a link needs several boots before the driver loads. To finish at once, run `strix-amdgpu install` (or `strix-amdgpu firmware`), which keeps what it fetched between runs and gives up only after 300 seconds without a file placed, or `doas gpufw --id <vendor>:<device> --fetch-limit stall fetch`. `strix-amdgpu uninstall` removes what an install that was cut short kept.
`--from DIR` installs from a directory when there is no network. The manifest shape is in
`schema/gpufw-manifest-1.schema.json` and is the same for every GPU vendor; `gpufw` itself names no vendor: each provider ships its own `share/gpufw/manifests/<provider>.json` (this package is the `amdgpu` provider) and `--id` finds the manifest that lists a device. See `man gpufw`.

## What happens when a card is installed

Firmware is never in the package and never in `kld_list`: `amdgpu` is loaded by `strix-amdgpu`, and only after
`gpufw` has verified the firmware of that card. Two things start it, and both follow the same order: a clean `gpufw verify` is the only thing that lets `kldload` run.

**At boot** (`rc.d/strix_amdgpu`, which runs `strix-amdgpu attach --auto --wait 60`):

1. `gpufw verify` re-hashes every file of the firmware set of the card (the card is resolved from the live PCI
   list by vendor and device ID, never by bus address).
2. If a file is missing or wrong, and only then, and only if the network is up, one `gpufw fetch` runs. It
   fetches only files named in the manifest, each checked against its pinned size and sha256 before it is
   moved into place. With no network the boot hook stops here and says why (`no-network`).
3. `gpufw verify` runs again.
4. Only a clean verify lets `strix-amdgpu` run `kldload amdgpu`. Any failure leaves `amdgpu` unloaded, prints the
   reason on the console and in syslog, and exits non-zero. A second run verifies the firmware again, finds the driver loaded and loads nothing.

**When a card appears** (`devd/strix-amdgpu.conf`, an `attach` rule for an AMD display-class device that vgapci has attached: vgapci attaches to every display device, so there is no "no driver" event; the rule matches vgapci's attach event by vendor and class, which fires on a hot plug and after `devctl attach`; devd also works through the attach events queued at boot, before the network and the rc script, so the hook does nothing while `strix_amdgpu_enable` is off and nothing until the rc script's attach has ended in this boot: the rc script serves the boot; after a fresh install the hook acts from the next boot, or from the next attach): the rule
runs `strix-amdgpu hook`, which takes the vendor and device ID from the event and then follows the same order as
boot for that device (`gpufw --id <vendor>:<device> verify`, one fetch only if a file is wrong and the network is
up, verify again, then load). A card whose firmware is already good causes no fetch and no network access. If amdgpu
is already loaded (a second card), its firmware is verified and fetched and nothing is loaded twice. A device whose ID
has no firmware set in the manifest is refused with one line naming the reason (`no-set`), status 3, and nothing is
loaded. Whatever either path fetches is recorded with the install, so `strix-amdgpu uninstall` removes it.

The settings of `gpufw` (transfer timeout, size slack, whether it may fetch at all) are in `gpufw.conf`; see
`man gpufw.conf`. Each has a short list of accepted values and a default, and a value outside it is refused.

## Layout

| Path | What is in it |
|---|---|
| `install.sh` | the one-line installer served with each release |
| `tools/` | the `strix-amdgpu` tool and its providers, the release builder, preflight, and the checking helpers (symbol and object checks for a built module, build-log summaries, delta scans); see `tools/README.md` |
| `overlay/` | the drm-kmod patch series, including the DCN 4.0.1 floating-point guard, and the port pin bump (`drm_v6.12.110_2`) with how to apply it |
| `firmware/` | the device and firmware manifest, the corresponding gpufw JSON, family-table inputs and generated output, the public key the prebuilt index is verified with (`prebuilt.pub`), the build pins, the loader-settings table and the panel-check patterns |
| `devd/`, `rc.d/` | the devd rule and the rc script the installer puts in place |
| `schema/` | the JSON Schemas of the firmware manifest and of the `gpufw` output (`samples.json` names a captured sample for each) |
| `man/`, `etc/` | `strix-amdgpu(8)`, `gpufw(8)`, `gpufw.conf(5)`, and the sample `gpufw.conf` (every setting at its default) |
| `tests/` | positive and negative tests for every tool; `make test` runs them all |
| `docs/` | the plan, the power-save design and test matrix, the base update, the backport list, the licence audit and the build evidence; indexed in `docs/README.md` |

## From a checkout

    make help
    make test                          # every positive and negative test (package, tools, real providers on fakes), no hardware
    make build                         # the real package tree in build/stage and the release directory in build/server
    make products                      # regenerate all five tables with STRIX_MESA_DIR set
    make manifest COMMIT=SHA           # rewrite the firmware manifest from the real files at that linux-firmware revision
    make install DESTDIR=/some/dir     # stage the package files into a tree
    make install YES=1                 # install the package files into this system

`make test` needs python3, mandoc, openssl, `cc` and `nm`; `make preflight` says what is missing and
`make install-deps` installs it.

## Trying it without the laptop

The tests drive everything from saved `pciconf -lv` output and kernel fixtures
(`tests/fixtures`) through test-only providers (`tests/providers`). The test harness is the
only way to select them: the installed tool always uses the real providers and refuses a
test provider outside the harness. Run `make test` as a normal user (not root) to see it work on any 16-CURRENT machine.

## Build and test matrix

`make test ARCH=amd64|arm64` runs the same suite for either architecture (`ARCH` may also be
set in the environment; it defaults to this machine, and `make arch` prints the one in use; it picks the kernel fixtures and the mock prebuilt module, so it is one parameter,
never a separate target). The package uses shell, Python and data, so the same tree builds on both.

| Arch | Where | Command | Status |
|---|---|---|---|
| arm64 | the arm64 host, locally | `make test ARCH=arm64` | passes (bmake and GNU make) |
| amd64 | a FreeBSD amd64 build host | `make test ARCH=amd64` | passes on the mock fixtures; a run on an amd64 host is not done yet |

A CI step for both architectures (one job, an `ARCH` parameter):

    make preflight && make test ARCH="$ARCH" YES=1

See `man strix-amdgpu` for every command, setting and exit status.


### Registering an AMD product

Add a directory in `firmware/amd/` and put its name once in `amd/products`
relative to `firmware/`. Each directory supplies a `family` seed. A product
with firmware also supplies `device`, `firmware` and `tunables` as in
`firmware/amd/navi44/`. Set `STRIX_MESA_DIR` to the pinned Mesa checkout
and run `make products` with the recorded pci.ids. Check in the generated
tables and manifests together with their registration files.

After `make manifest` with the pinned Mesa checkout, run `make products`
again and check in all changes to these files together.

    firmware/amd/devices.header
    firmware/amd/navi33/firmware
    firmware/amd/navi44/firmware
    firmware/amd/strix/firmware
    firmware/devices.manifest
    firmware/families.seed
    firmware/families.table
    firmware/gpufw-manifest.json
    firmware/tunables.table

### Protected seat evidence

With a real release installed, preview the plan with
`sh tests/live/run.sh --dry-run NEW_ABSOLUTE_DIRECTORY 1002:7590 HTTPS_PREBUILT_DIRECTORY`.
Omit `--dry-run` to fetch and repair the firmware in that new directory
and check the matching signed prebuilt archive and a damaged signature.
Only on a protected test boot, add `--attach pciD:B:S:F` for an already
unbound AMD display device with devd running, or `--rc-start` for the
installed rc script. Each option may load the driver. The script never
detaches an active card.
