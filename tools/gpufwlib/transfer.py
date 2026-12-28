# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
import errno
import os
import resource
import selectors
import signal
import stat
import subprocess
import time
from .common import (
    DIAGNOSTIC_LIMIT, FETCH_CUT_OFF, FETCH_IPV4_FLAG, FETCH_NOT_FOUND, FETCH_PROGRAM_ABSOLUTE,
    FETCH_TIMEOUT_FACTOR, HASH_BLOCK, HTTP_NOT_FOUND, KNOB_SLACK, KNOB_TIMEOUT, R_FETCH_FAILED,
    R_NONE, R_OVERSIZE, R_SOURCE_MISSING, R_TRUNCATED,
)


# ---- fetching ---------------------------------------------------------------------------
def limit_size(nbytes):
    def apply():
        resource.setrlimit(resource.RLIMIT_FSIZE, (nbytes, nbytes))
    return apply


def fetch_program():
    """fetch(1), always the absolute one: the caller's PATH is not trusted, root or not, delegated or not."""
    return FETCH_PROGRAM_ABSOLUTE


IPV4_ONLY = []   # [FETCH_IPV4_FLAG] after an IPv6 transfer timed out in this run


def run_fetcher(args, url, dest, cap):
    """Run the fetcher for one file; returns 0, FETCH_NOT_FOUND or 1. fetch(1) that waited out its whole timeout is
    asked again for IPv4 only, and the rest of the run asks for IPv4 from the start."""
    if args.fetcher:
        return run_command([args.fetcher, url, dest], args, cap)
    base = [fetch_program()]
    tail = ["-q", "-T", str(args.cfg[KNOB_TIMEOUT]), "-o", dest, url]
    started = time.monotonic()
    st = run_command(base + IPV4_ONLY + tail, args, cap)
    waited = time.monotonic() - started >= args.cfg[KNOB_TIMEOUT]
    if IPV4_ONLY and st == 1:   # an IPv6-only host: IPv4 was not the way after all; ask without the flag
        st = run_command(base + tail, args, cap)
        if st == 0:
            del IPV4_ONLY[:]
        return st
    if IPV4_ONLY or not waited:
        return st
    if st == 0:   # fetch(1) tried IPv6, waited, and fell back to IPv4 by itself: the next file asks for IPv4 from the start
        IPV4_ONLY.append(FETCH_IPV4_FLAG)
    elif st == 1:
        st = run_command(base + [FETCH_IPV4_FLAG] + tail, args, cap)
        if st == 0:
            IPV4_ONLY.append(FETCH_IPV4_FLAG)
    return st


def read_diagnostics(pipe, deadline, tail):
    with selectors.DefaultSelector() as poll:
        poll.register(pipe, selectors.EVENT_READ)
        while time.monotonic() < deadline:
            if not poll.select(deadline - time.monotonic()):
                break
            block = os.read(pipe.fileno(), DIAGNOSTIC_LIMIT)
            if not block:
                return
            tail.extend(block)
            del tail[:-DIAGNOSTIC_LIMIT]
    raise TimeoutError("fetch diagnostics timed out")


def transfer(cmd, timeout, cap, tail):
    deadline = time.monotonic() + timeout
    with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                          stderr=subprocess.PIPE, env=dict(os.environ, LC_ALL="C"),
                          preexec_fn=limit_size(cap)) as child:
        try:
            read_diagnostics(child.stderr, deadline, tail)
            return child.wait(timeout=max(0, deadline - time.monotonic()))
        except (OSError, subprocess.TimeoutExpired):
            child.kill()
            raise


def run_command(cmd, args, cap):
    tail = bytearray()
    try:
        status = transfer(cmd, args.cfg[KNOB_TIMEOUT] * FETCH_TIMEOUT_FACTOR, cap, tail)
    except (OSError, subprocess.SubprocessError):
        return 1
    if status == 0:
        return 0
    if status == -signal.SIGXFSZ:
        return FETCH_CUT_OFF
    if args.fetcher:
        return FETCH_NOT_FOUND if status == FETCH_NOT_FOUND else 1
    diagnostic = b"No such file or directory" if cmd[-1].startswith("file://") else HTTP_NOT_FOUND
    return FETCH_NOT_FOUND if tail.rstrip().endswith(b": " + diagnostic) else 1


def copy_pinned(source, output, remaining):
    while remaining:
        block = source.read(min(remaining, HASH_BLOCK))
        if not block:
            return R_TRUNCATED
        output.write(block)
        remaining -= len(block)
    return R_OVERSIZE if source.read(1) else R_NONE


def copy_local(directory, f, dest):
    src = os.path.join(directory, f["name"])
    try:   # a link is never followed (it would let a caller probe a file root can read); it answers as absent
        fd = os.open(src, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as e:
        return R_SOURCE_MISSING if e.errno in (errno.ENOENT, errno.ELOOP, errno.EMLINK, errno.ENOTDIR) else R_FETCH_FAILED
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            return R_SOURCE_MISSING
        if info.st_size > f["size"]:
            return R_OVERSIZE
        with os.fdopen(fd, "rb", closefd=False) as i, open(dest, "wb") as o:
            return copy_pinned(i, o, f["size"])
    except OSError:
        return R_FETCH_FAILED
    finally:
        os.close(fd)


def get_source(args, f, dest):
    """Put the file's bytes in dest. Returns a reason (R_NONE when it worked)."""
    cap = f["size"] + args.cfg[KNOB_SLACK]
    if args.src_from:
        return copy_local(args.src_from, f, dest)
    st = run_fetcher(args, f["url"], dest, cap)
    if st == FETCH_CUT_OFF:
        return R_OVERSIZE
    if st == FETCH_NOT_FOUND:
        return R_SOURCE_MISSING
    if st != 0:
        return R_FETCH_FAILED
    return R_NONE
