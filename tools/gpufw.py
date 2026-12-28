# gpufw: fetch, verify and install GPU firmware named by a sha256-pinned manifest.
# SPDX-License-Identifier: BSD-2-Clause
#
# The manifest (schema/gpufw-manifest-1.schema.json) lists each firmware file with the
# URL it is fetched from and the sha256 it must have. Nothing here ships firmware: a
# file is fetched, checked against its pinned size and hash, and only then moved into
# place with one rename, so a reader never sees a partial or unchecked file.
# One tool, one manifest shape for every vendor; the provider is the manifest.
import argparse
import json
import os
import sys

# Isolated Python omits the script directory. Import only from the real package
# location, while manifest discovery still follows the invocation path.
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from gpufwlib.common import (
    COMMANDS, CONFIG_ENV, DEFAULT_CONFIG, DEFAULT_ROOT, EXIT_OK, EXIT_USAGE, FIXED_MANIFEST_DIR,
    Fail, LIMIT_STALL, LIMIT_TOTAL, MANIFEST_VERSION_RE, TOOL, VERSION, delegated,
)
from gpufwlib.parsing import convert, load_manifest, read_config, resolve_manifest, select
from gpufwlib.presentation import Output, cmd_config, make_result
from gpufwlib.installation import cmd_fetch, cmd_list, cmd_verify, worst


# ---- main ---------------------------------------------------------------------------------
USAGE = """usage: gpufw [options] COMMAND [FILE]

Fetch, verify and install GPU firmware named by a sha256-pinned manifest. Firmware is
never in the package: each file is fetched, checked against its pinned size and sha256,
and only then moved into place with one rename.

commands:
  fetch      place the files of the selected sets that are missing or do not match
  verify     check the installed files against the manifest; status 1 when one is bad or missing
  status     same as verify, in words for people
  list       the manifest: one line per file with whether it is installed
  convert F  read the line manifest F (firmware/devices.manifest) and print a gpufw manifest
  config     the knobs of the config file: value, default and what each accepts

options:
  --manifest FILE   the manifest (GPUFW_MANIFEST); by default the one of the provider (below)
  --manifests DIR   the directory of provider manifests, one DIR/<provider>.json each (default beside the tool,
                    else %(manifests)s)
  --provider NAME   use the manifest of this provider; --id finds it by the device, and with one provider
                    there is nothing to choose
  --root DIR        the firmware root; files go in DIR/<install_dir> (default %(root)s)
  --set NAME        work on one set
  --id VENDOR:DEV   work on the set of this PCI id, such as abcd:0123; it also picks the provider
  --config FILE     the config file (default %(config)s, or GPUFW_CONFIG); see gpufw.conf(5)
  --from DIR        take the files from DIR instead of fetching them
  --fetcher CMD     fetch with CMD URL DEST (exit 0 done, 2 not found, else failed)
  -n, --dry-run     change nothing; say what would be placed
  --json            one JSON object (schema/gpufw-result-1.schema.json)
  --jsonl           one JSON line per file, then a summary (schema/gpufw-event-1.schema.json)
  --manifest-version V  with convert: the version of the manifest written, such as 2026.12.1
  --vendor V, --package P, --install-dir D  with convert: what the manifest says (all three are needed)
  --version         print the tool version
  -h, --help        this text

exit status: 0 done, 1 a file or the manifest failed its check, 2 wrong use,
3 the firmware or manifest could not be had, 4 another run holds the lock.
""" % {"manifests": FIXED_MANIFEST_DIR, "root": DEFAULT_ROOT, "config": DEFAULT_CONFIG}


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise Fail(EXIT_USAGE, "", message + " (see gpufw --help)")


def parse(argv):
    p = Parser(add_help=False, prog=TOOL)
    p.add_argument("command", nargs="?")
    p.add_argument("file", nargs="?")
    p.add_argument("--manifest", default=os.environ.get("GPUFW_MANIFEST"))
    p.add_argument("--manifests")
    p.add_argument("--provider")
    p.add_argument("--root", default=DEFAULT_ROOT)
    p.add_argument("--config", default=os.environ.get(CONFIG_ENV, DEFAULT_CONFIG))
    p.add_argument("--set")
    p.add_argument("--id")
    p.add_argument("--from", dest="src_from")
    p.add_argument("--fetcher")
    p.add_argument("--fetch-limit", choices=(LIMIT_TOTAL, LIMIT_STALL), default=LIMIT_TOTAL)
    p.add_argument("-n", "--dry-run", action="store_true")
    p.add_argument("--json", action="store_true")
    p.add_argument("--jsonl", action="store_true")
    p.add_argument("--manifest-version")
    p.add_argument("--vendor")
    p.add_argument("--package")
    p.add_argument("--install-dir")
    p.add_argument("--version", action="store_true")
    p.add_argument("-h", "--help", action="store_true")
    return p.parse_intermixed_args(argv)


def check_delegated(args):
    """A delegated root run uses the installed manifest and the default root, fetches with fetch(1)
    and reads no directory of the caller: the options that would point it elsewhere are refused."""
    if not delegated():
        return
    if args.command == "convert" or args.file is not None:
        raise Fail(EXIT_USAGE, "", "positional files and convert are refused for delegated root")
    for name, given in (("--fetcher", args.fetcher), ("--manifest", args.manifest), ("--manifests", args.manifests),
                        ("--root", args.root != DEFAULT_ROOT), ("--config", args.config != DEFAULT_CONFIG),
                        ("--from", args.src_from)):
        if given:
            raise Fail(EXIT_USAGE, "", "%s is refused when gpufw runs as root for another user; "
                       "run it as that user with a root of its own, or as root directly" % name)


def validate_command(args):
    if args.json and args.jsonl:
        raise Fail(EXIT_USAGE, "", "give --json or --jsonl, not both")
    if args.command not in COMMANDS:
        raise Fail(EXIT_USAGE, "", "a command is needed: %s (see --help)" % " ".join(COMMANDS))
    if args.manifest_version and args.command != "convert":
        raise Fail(EXIT_USAGE, "", "--manifest-version only goes with convert")
    if args.manifest_version and not MANIFEST_VERSION_RE.fullmatch(args.manifest_version):
        raise Fail(EXIT_USAGE, "", "--manifest-version must be three numbers such as 2026.12.1 (got %s)" % args.manifest_version)
    check_delegated(args)


def print_conversion(args):
    if not args.file:
        raise Fail(EXIT_USAGE, "", "convert needs the line manifest to read")
    ver = args.manifest_version or VERSION
    for opt, val in (("--vendor", args.vendor), ("--package", args.package), ("--install-dir", args.install_dir)):
        if not val:
            raise Fail(EXIT_USAGE, "", "convert needs %s (what the manifest says about its vendor, package and install directory)" % opt)
    print(json.dumps(convert(args.file, ver, args.vendor, args.package, args.install_dir), indent=1))


def run_files(args, m, sets, out):
    if args.command == "fetch":
        return cmd_fetch(args, m, sets, out)
    if args.command == "list":
        return cmd_list(args, m, sets, out)
    return cmd_verify(args, m, sets, out)


def main(argv):
    try:
        args = parse(argv)
    except Fail as e:
        sys.stderr.write("%s: %s\n" % (TOOL, e.message))
        return e.status
    if args.help:
        sys.stdout.write(USAGE)
        return EXIT_OK
    if args.version:
        print("%s %s" % (TOOL, VERSION))
        return EXIT_OK
    return execute(args)


def execute(args):
    mode = "text"
    if args.json:
        mode = "json"
    elif args.jsonl:
        mode = "jsonl"
    out = Output(mode)
    result_cmd = args.command or ""
    m = None
    files = []
    try:
        validate_command(args)
        if args.command == "convert":
            print_conversion(args)
            return EXIT_OK
        args.cfg = read_config(args.config)
        if args.command == "config":
            cmd_config(args, args.cfg, out)
            return EXIT_OK
        m = load_manifest(resolve_manifest(args, sys.argv[0]))
        sets = select(m, args)
        files = run_files(args, m, sets, out)
        st = worst(files) if args.command != "list" else EXIT_OK
        out.done(make_result(result_cmd, args.dry_run, args.root, m, files, st))
        return st
    except Fail as e:
        sys.stderr.write("%s: %s%s\n" % (TOOL, "%s: " % e.reason if e.reason else "", e.message))
        if mode != "text" and args.command in COMMANDS and args.command != "convert":
            out.done(make_result(result_cmd, args.dry_run, args.root, m, files, e.status, e.message))
        return e.status


if __name__ == "__main__":
    # The launcher passes its invocation path before the user arguments.
    sys.argv.pop(0)
    sys.exit(main(sys.argv[1:]))
