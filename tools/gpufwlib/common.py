# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
import os
import re


TOOL = "gpufw"
VERSION = "2026.12.1"
SCHEMA = 1

# exit statuses
EXIT_OK = 0
EXIT_FAILED = 1       # a file does not match its pin, a write failed, the manifest is bad
EXIT_USAGE = 2        # an option or word the command does not take
EXIT_UNAVAILABLE = 3  # the firmware or the manifest could not be had
EXIT_LOCKED = 4       # another run holds the lock

# actions and reasons: the only words the output uses
ACT_PLACED = "placed"
ACT_REPLACED = "replaced"
ACT_PRESENT = "present"
ACT_WOULD_PLACE = "would-place"
ACT_WOULD_REPLACE = "would-replace"
ACT_SKIPPED = "skipped-optional"
ACT_MISSING = "missing"
ACT_BAD = "bad"
ACT_FAILED = "failed"
R_NONE = ""
R_BAD_SHA = "bad-sha256"
R_TRUNCATED = "truncated"
R_OVERSIZE = "oversize"
R_FETCH_FAILED = "fetch-failed"
R_SOURCE_MISSING = "source-missing"
R_WRITE_FAILED = "write-failed"
R_MISSING = "missing"
R_OPTIONAL_ABSENT = "optional-absent"
R_BAD_MANIFEST = "bad-manifest"
R_NO_MANIFEST = "no-manifest"
R_BAD_CONFIG = "bad-config"
R_FETCH_DISABLED = "fetch-disabled"
R_NO_SET = "no-set"
R_LOCKED = "locked"
TRIED_KEY = "tried"   # false on a file the fetch never started
TEXT_NOT_TRIED = "not tried"
R_SYMLINK = "symlink"
EXIT_OF_REASON = {R_BAD_SHA: EXIT_FAILED, R_TRUNCATED: EXIT_FAILED, R_OVERSIZE: EXIT_FAILED,
                  R_WRITE_FAILED: EXIT_FAILED, R_MISSING: EXIT_FAILED, R_SYMLINK: EXIT_FAILED,
                  R_FETCH_FAILED: EXIT_UNAVAILABLE, R_SOURCE_MISSING: EXIT_UNAVAILABLE,
                  R_FETCH_DISABLED: EXIT_UNAVAILABLE}

# the fetcher protocol: FETCHER URL DEST exits 0 (file in DEST), FETCH_NOT_FOUND (the
# source has no such file) or anything else (the transfer failed)
FETCH_NOT_FOUND = 2
FETCH_CUT_OFF = 3   # (internal) the transfer was stopped by the size limit
FETCH_PROGRAM_ABSOLUTE = "/usr/bin/fetch"
MANIFEST_VERSION_RE = re.compile(r"\d+\.\d+\.\d+", re.ASCII)
HTTP_NOT_FOUND = b"Not Found"  # what fetch(1) prints for a 404
# One fetch is bounded as a whole, so a boot that waits for it cannot wait long: the first transfer that fails stops it
# (a network that fails once fails for every file), and after FETCH_TOTAL_SECONDS no further file is started.
FETCH_LIMIT_SECONDS = 300   # one value for both limits: the whole fetch (boot, devd) and the time without a file placed (install)
FETCH_TOTAL_SECONDS = FETCH_LIMIT_SECONDS
# Install and firmware keep what they fetched between runs, so a slow link that makes progress must not be cut off by
# the total: with --fetch-limit stall the clock restarts at every file that was placed, and the limit is this long
# without progress.
FETCH_STALL_SECONDS = FETCH_LIMIT_SECONDS
LIMIT_TOTAL, LIMIT_STALL = "total", "stall"
# fetch(1) asked for IPv4 only, once an IPv6 transfer timed out (a network that has no IPv6 route to the internet)
FETCH_IPV4_FLAG = "-4"
# Another run (the rc script and a devd event can start together) holds the lock of the directory: wait this long for it.
LOCK_WAIT_SECONDS = 60
LOCK_POLL_SECONDS = 0.25
FETCH_TIMEOUT_FACTOR = 2        # a run of the fetcher may take this many times the transfer timeout
DEFAULT_ROOT = "/boot/firmware"
# One manifest per provider (the package of one vendor's firmware): <prefix>/share/gpufw/manifests/<provider>.json,
# found beside the tool by the path it was run as (a link is not resolved), or in the fixed installed directory
# when there is none there (a checkout) or when the run is root for another user.
MANIFEST_SUBDIR = os.path.join("share", "gpufw", "manifests")
FIXED_MANIFEST_DIR = "/usr/local/share/gpufw/manifests"
MANIFEST_SUFFIX = ".json"
PROVIDER_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]*$")
DEFAULT_CONFIG = "/usr/local/etc/gpufw.conf"
DELEGATION_VARS = ("DOAS_USER", "SUDO_USER")
CONFIG_ENV = "GPUFW_CONFIG"
LOCK_NAME = ".gpufw.lock"
TEMP_PREFIX = ".gpufw."
TEMP_FILE = "file"
FILE_MODE = 0o444
DIR_MODE = 0o755
DOCUMENT_LIMIT = 1 << 20  # bytes per config, JSON manifest or conversion input
DIAGNOSTIC_LIMIT = 8192  # keep only the tail of fetch(1)'s diagnostics
HASH_BLOCK = 1 << 20
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*$")
SET_RE = re.compile(r"^[a-z0-9][a-z0-9_-]*$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
ID_RE = re.compile(r"^[0-9a-f]{4}:[0-9a-f]{4}$")
COMMANDS = ("fetch", "verify", "status", "list", "convert", "config")


class Fail(Exception):
    def __init__(self, status, reason, message):
        Exception.__init__(self, message)
        self.status, self.reason, self.message = status, reason, message


def version_obj(text):
    parts = [int(re.sub(r"\D.*$", "", p) or 0) for p in (text.split(".") + ["0", "0", "0"])[:3]]
    return {"string": text, "major": parts[0], "minor": parts[1], "patch": parts[2]}


# ---- the config file (gpufw.conf(5)): every knob, its accepted values and its default, in one table ----
KNOB_TIMEOUT = "timeout"
KNOB_SLACK = "slack"
KNOB_FETCH = "fetch"
KIND_RANGE = "range"
KIND_SET = "set"
FETCH_AUTO = "auto"
FETCH_NEVER = "never"
TIMEOUT_MIN, TIMEOUT_MAX, TIMEOUT_DEFAULT = 1, 600, 60                  # seconds per transfer
SLACK_MIN, SLACK_MAX, SLACK_DEFAULT = 0, 1 << 20, 4096                  # bytes above the pinned size
KNOBS = {  # name: (kind, accepted, default)
    KNOB_TIMEOUT: (KIND_RANGE, (TIMEOUT_MIN, TIMEOUT_MAX), TIMEOUT_DEFAULT),
    KNOB_SLACK: (KIND_RANGE, (SLACK_MIN, SLACK_MAX), SLACK_DEFAULT),
    KNOB_FETCH: (KIND_SET, (FETCH_AUTO, FETCH_NEVER), FETCH_AUTO),
}
KNOB_ORDER = (KNOB_TIMEOUT, KNOB_SLACK, KNOB_FETCH)
CONFIG_LINE_RE = re.compile(r'^([a-z_]+)=("([^"]*)"|[^"\s]*)$')
NUMBER_RE = re.compile(r"^(0|[1-9]\d{0,8})$", re.ASCII)

def delegated():
    """True when this run is root acting for someone else (doas, sudo): the caller must not steer it."""
    return os.geteuid() == 0 and any(v in os.environ for v in DELEGATION_VARS)
