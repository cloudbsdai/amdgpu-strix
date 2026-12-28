# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
import fcntl
import hashlib
import os
import shutil
import stat
import sys
import tempfile
import time
from .common import (
    ACT_BAD, ACT_FAILED, ACT_MISSING, ACT_PLACED, ACT_PRESENT, ACT_REPLACED, ACT_SKIPPED,
    ACT_WOULD_PLACE, ACT_WOULD_REPLACE, DIR_MODE, EXIT_FAILED, EXIT_LOCKED, EXIT_OF_REASON,
    EXIT_OK, EXIT_UNAVAILABLE, FETCH_NEVER, FETCH_STALL_SECONDS, FETCH_TOTAL_SECONDS, FILE_MODE,
    Fail, HASH_BLOCK, KNOB_FETCH, LIMIT_STALL, LOCK_NAME, LOCK_POLL_SECONDS, LOCK_WAIT_SECONDS,
    R_BAD_SHA, R_FETCH_DISABLED, R_FETCH_FAILED, R_LOCKED, R_MISSING, R_NONE, R_OPTIONAL_ABSENT,
    R_OVERSIZE, R_SOURCE_MISSING, R_SYMLINK, R_TRUNCATED, R_WRITE_FAILED, TEMP_FILE,
    TEMP_PREFIX, TOOL, TRIED_KEY,
)
from .presentation import entry
from .transfer import get_source


def sha256_of(path, size):
    h = hashlib.sha256()
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    with os.fdopen(fd, "rb") as stream:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        while size:
            block = stream.read(min(size, HASH_BLOCK))
            if not block:
                return None
            h.update(block)
            size -= len(block)
        if stream.read(1):
            return None
    return h.hexdigest()


def judge(dest, f):
    """The reason a downloaded file is refused, or R_NONE."""
    try:
        n = os.path.getsize(dest)
    except OSError:
        return R_FETCH_FAILED
    if n < f["size"]:
        return R_TRUNCATED
    if n > f["size"]:
        return R_OVERSIZE
    if sha256_of(dest, f["size"]) != f["sha256"]:
        return R_BAD_SHA
    return R_NONE


def state_of(path, f):
    """absent, good or bad for an installed file. Only a file that is not there is absent: one that
    cannot be looked at (a directory without search permission) cannot match its pin."""
    if os.path.islink(path):
        return "bad", R_BAD_SHA   # a link is never a good file (it could lead anywhere): it is not the pinned file
    try:
        os.stat(path)
    except (FileNotFoundError, NotADirectoryError):
        return "absent", R_MISSING
    except OSError:
        return "bad", R_BAD_SHA
    if not os.path.isfile(path):
        return "bad", R_BAD_SHA
    try:
        if os.path.getsize(path) != f["size"]:
            return "bad", R_BAD_SHA
        if sha256_of(path, f["size"]) != f["sha256"]:
            return "bad", R_BAD_SHA
    except OSError:
        return "bad", R_BAD_SHA  # cannot be read: it cannot match its pin
    return "good", R_NONE


def refuse_linked_dir(destdir):
    """The firmware directory is read and written as itself, never through a link."""
    if os.path.islink(destdir):
        raise Fail(EXIT_FAILED, R_SYMLINK, "%s is a symbolic link; refusing to read or write firmware through it" % destdir)


def install_one(args, destdir, setname, f, may_fetch=True):
    final = os.path.join(destdir, f["name"])
    state, _ = state_of(final, f)
    if state == "good":
        return entry(setname, f, ACT_PRESENT)
    if args.dry_run:
        return entry(setname, f, ACT_WOULD_REPLACE if state == "bad" else ACT_WOULD_PLACE)
    optional_absent = f["optional"] and state == "absent"
    if not may_fetch:
        e = entry(setname, f, ACT_FAILED, R_FETCH_FAILED)   # an earlier transfer failed or the time limit passed
        e[TRIED_KEY] = False
        return e
    if args.cfg[KNOB_FETCH] == FETCH_NEVER and not args.src_from:
        if optional_absent:
            return entry(setname, f, ACT_SKIPPED, R_OPTIONAL_ABSENT)
        return entry(setname, f, ACT_FAILED, R_FETCH_DISABLED)   # fetching is off (gpufw.conf); --from DIR still places files
    try:
        work = tempfile.mkdtemp(prefix=TEMP_PREFIX, dir=destdir)   # the fetcher makes its own file in here
    except OSError:
        return entry(setname, f, ACT_FAILED, R_WRITE_FAILED)
    try:
        return place_source(args, setname, f, final, state, os.path.join(work, TEMP_FILE))
    finally:
        shutil.rmtree(work, ignore_errors=True)


def place_source(args, setname, f, final, state, tmp):
    why = get_source(args, f, tmp)
    if why == R_NONE:
        why = judge(tmp, f)
    if why != R_NONE:
        if why == R_SOURCE_MISSING and f["optional"] and state == "absent":
            return entry(setname, f, ACT_SKIPPED, R_OPTIONAL_ABSENT)
        return entry(setname, f, ACT_FAILED, why)
    try:
        os.chmod(tmp, FILE_MODE)
        with open(tmp, "rb") as t:
            os.fsync(t.fileno())
        os.rename(tmp, final)
    except OSError:
        return entry(setname, f, ACT_FAILED, R_WRITE_FAILED)
    return entry(setname, f, ACT_REPLACED if state == "bad" else ACT_PLACED)



# ---- commands ---------------------------------------------------------------------------
def worst(files):
    st = EXIT_OK
    for e in files:
        if not e["ok"]:
            s = EXIT_OF_REASON.get(e["reason"], EXIT_FAILED)
            st = EXIT_FAILED if EXIT_FAILED in (st, s) else s
    return st


def take_lock(lock, destdir):
    """The directory's lock, waited for up to LOCK_WAIT_SECONDS: another run (boot and devd at once) usually finishes first."""
    deadline = time.monotonic() + LOCK_WAIT_SECONDS
    while True:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return
        except BlockingIOError:
            if time.monotonic() >= deadline:
                raise Fail(EXIT_LOCKED, R_LOCKED, "another gpufw run holds the lock on %s (waited %d seconds)" % (destdir, LOCK_WAIT_SECONDS))
            time.sleep(LOCK_POLL_SECONDS)
        except OSError as e:
            raise Fail(EXIT_FAILED, R_WRITE_FAILED, "cannot lock %s: %s" % (destdir, e.strerror))


def prepare_directory(destdir):
    try:
        os.makedirs(destdir, DIR_MODE, exist_ok=True)
        lock = open(os.path.join(destdir, LOCK_NAME), "a")
    except OSError as e:
        raise Fail(EXIT_FAILED, R_WRITE_FAILED, "cannot prepare %s: %s" % (destdir, e.strerror))
    try:
        take_lock(lock, destdir)
        refuse_linked_dir(destdir)   # the directory may have been swapped while the lock was waited for
    except Fail:
        lock.close()
        raise
    return lock


def cmd_fetch(args, m, sets, out):
    destdir = os.path.join(args.root, m["install_dir"])
    refuse_linked_dir(destdir)
    if args.src_from and not os.path.isdir(args.src_from):
        raise Fail(EXIT_UNAVAILABLE, R_FETCH_FAILED, "--from %s is not a directory" % args.src_from)
    lock = None
    if not args.dry_run:
        lock = prepare_directory(destdir)
    try:
        return fetch_files(args, destdir, sets, out)
    finally:
        if lock:
            lock.close()


def entries(sets):
    for group in sets:
        for item in group["files"]:
            yield group["name"], item


def fetch_files(args, destdir, sets, out):
    files = []
    started = time.monotonic()
    stalled = args.fetch_limit == LIMIT_STALL
    allowed = FETCH_STALL_SECONDS if stalled else FETCH_TOTAL_SECONDS
    stopped = ""
    for name, f in entries(sets):
        if not stopped and time.monotonic() - started >= allowed:
            stopped = ("%d seconds passed without a file placed" if stalled else "the time limit of %d seconds for the whole fetch passed") % allowed
        e = install_one(args, destdir, name, f, may_fetch=not stopped)
        if stalled and e["action"] in (ACT_PLACED, ACT_REPLACED):
            started = time.monotonic()
        if not stopped and e["reason"] == R_FETCH_FAILED and e["action"] == ACT_FAILED and not args.dry_run:
            stopped = "a transfer failed"
        files.append(e)
        out.file(e)
    if stopped:
        sys.stderr.write("%s: fetch stopped, %s; the files not yet fetched were not tried\n" % (TOOL, stopped))
    return files


def installed_entry(destdir, setname, f):
    """The entry for one file as installed: present, bad, missing, or an optional one that is absent."""
    state, why = state_of(os.path.join(destdir, f["name"]), f)
    if state == "good":
        return entry(setname, f, ACT_PRESENT)
    if state == "bad":
        return entry(setname, f, ACT_BAD, why)
    if f["optional"]:
        return entry(setname, f, ACT_SKIPPED, R_OPTIONAL_ABSENT)
    return entry(setname, f, ACT_MISSING, why)


def cmd_verify(args, m, sets, out):
    destdir = os.path.join(args.root, m["install_dir"])
    refuse_linked_dir(destdir)
    files = []
    for s in sets:
        for f in s["files"]:
            e = installed_entry(destdir, s["name"], f)
            files.append(e)
            if args.command == "verify" or (args.command == "status" and out.mode != "text"):
                out.file(e)
    return files


def cmd_list(args, m, sets, out):
    destdir = os.path.join(args.root, m["install_dir"])
    refuse_linked_dir(destdir)
    files = []
    if out.mode == "text":
        print("%-8s %-36s %9s %-12s %s" % ("SET", "FILE", "SIZE", "SHA256", "STATE"))
    for s in sets:
        for f in s["files"]:
            e = installed_entry(destdir, s["name"], f)
            files.append(e)
            if out.mode == "text":
                print("%-8s %-36s %9d %-12s %s%s" % (s["name"], f["name"], f["size"], f["sha256"][:12], e["action"], " (optional)" if f["optional"] else ""))
            elif out.mode == "jsonl":
                out.file(e)
    return files
