# gpufw_limits_unit.py: the limits of a gpufw fetch, run in process on the fixture manifest and a stand-in
# fetcher script: it stops at the first transfer failure, it stops at its total time limit, it waits a bounded
# time for another run's lock and then says so, and fetch(1) is the absolute one, never found through PATH.
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
import contextlib
import errno
import fcntl
import importlib.machinery
import importlib.util
import io
import os
import stat
import sys
import tempfile
import threading
import time

TOOL, FIXTURE_MANIFEST, SOURCE_DIR = sys.argv[1], sys.argv[2], sys.argv[3]
FAILING_FILES = 3          # the files the fixture's strix set has
SLOW_SECONDS = 2
TOTAL_LIMIT_SECONDS = 1
LOCK_WAIT_SECONDS = 1
LOCK_RELEASE_SECONDS = 0.3

loader = importlib.machinery.SourceFileLoader("gpufw_tool", TOOL)
spec = importlib.util.spec_from_loader("gpufw_tool", loader)
G = importlib.util.module_from_spec(spec)
loader.exec_module(G)
from gpufwlib import common, installation, transfer
fails = 0


def check(name, got, want):
    global fails
    if got == want:
        print("ok   %s" % name)
    else:
        print("FAIL %s (got %r, want %r)" % (name, got, want))
        fails += 1


def script(path, body):
    with open(path, "w") as f:
        f.write("#!/bin/sh\n" + body)
    os.chmod(path, stat.S_IRWXU)


def run(argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        rc = G.main(argv)
    return rc, out.getvalue(), err.getvalue()


START_TOTAL, START_STALL, START_PROGRAM = installation.FETCH_TOTAL_SECONDS, installation.FETCH_STALL_SECONDS, transfer.FETCH_PROGRAM_ABSOLUTE


with tempfile.TemporaryDirectory() as t:
    calls = os.path.join(t, "calls")
    base = ["--manifest", FIXTURE_MANIFEST, "--config", os.path.join(t, "none.conf"), "--set", "strix", "--json"]

    # the first transfer failure ends the run: the others are not tried and are reported not fetched
    fail1 = os.path.join(t, "fail1.sh")
    script(fail1, 'echo x >> "%s"\nexit 1\n' % calls)
    rc, out, err = run(base + ["--root", os.path.join(t, "r1"), "--fetcher", fail1, "fetch"])
    n = len(open(calls).read().split()) if os.path.exists(calls) else 0
    check("a transfer failure stops the fetch: the fetcher ran once", n, 1)
    check("a transfer failure ends with status 3 (could not be had)", rc, common.EXIT_UNAVAILABLE)
    check("the file that failed is fetch-failed and the rest were not tried", (out.count('"reason": "fetch-failed"'), out.count('"tried": false')), (FAILING_FILES, FAILING_FILES - 1))

    # a file the source does not have is not a transfer failure: the next one is tried
    if os.path.exists(calls):
        os.remove(calls)
    notfound = os.path.join(t, "notfound.sh")
    script(notfound, 'echo x >> "%s"\nexit %d\n' % (calls, transfer.FETCH_NOT_FOUND))
    rc, out, err = run(base + ["--root", os.path.join(t, "r2"), "--fetcher", notfound, "fetch"])
    n = len(open(calls).read().split())
    check("a missing source file does not stop the fetch: every file is tried", n, FAILING_FILES)

    # the total time limit: after it, the rest are not tried
    if os.path.exists(calls):
        os.remove(calls)
    slow = os.path.join(t, "slow.sh")
    script(slow, 'echo x >> "%s"\nsleep %d\ncp "%s/${1##*/}" "$2"\n' % (calls, SLOW_SECONDS, SOURCE_DIR))
    installation.FETCH_TOTAL_SECONDS = TOTAL_LIMIT_SECONDS
    rc, out, err = run(base + ["--root", os.path.join(t, "r3"), "--fetcher", slow, "fetch"])
    n = len(open(calls).read().split())
    check("the total time limit stops the fetch after the file in progress", n, 1)
    check("the files not started are marked tried false", (out.count('"tried": false'), out.count('"reason": "fetch-failed"')), (FAILING_FILES - 1, FAILING_FILES - 1))
    check("the limit is named in the message", "time limit" in err, True)
    check("the limit ends with status 3", rc, common.EXIT_UNAVAILABLE)

    # the stall limit (install and firmware): the clock restarts with every file placed, so a slow link that makes
    # progress is never cut off by the total
    if os.path.exists(calls):
        os.remove(calls)
    installation.FETCH_TOTAL_SECONDS = TOTAL_LIMIT_SECONDS
    installation.FETCH_STALL_SECONDS = SLOW_SECONDS * 2
    rc, out, err = run(base + ["--fetch-limit", "stall", "--root", os.path.join(t, "r11"), "--fetcher", slow, "fetch"])
    n = len(open(calls).read().split())
    check("the stall limit does not cut off a link that makes progress: every file is fetched", (n, rc), (FAILING_FILES, G.EXIT_OK))
    installation.FETCH_TOTAL_SECONDS, installation.FETCH_STALL_SECONDS = START_TOTAL, START_STALL

    # the lock: another run holds it; wait a bounded time, then say so plainly
    installation.LOCK_WAIT_SECONDS = LOCK_WAIT_SECONDS
    root4 = os.path.join(t, "r4")
    destdir = os.path.join(root4, "amdgpu")
    os.makedirs(destdir)
    holder = open(os.path.join(destdir, installation.LOCK_NAME), "a")
    fcntl.flock(holder, fcntl.LOCK_EX)
    started = time.monotonic()
    rc, out, err = run(base + ["--root", root4, "--fetcher", slow, "fetch"])
    waited = time.monotonic() - started
    check("a held lock ends with the locked status", rc, common.EXIT_LOCKED)
    check("the message says another run holds the lock", "another gpufw run holds the lock" in err, True)
    check("the reason is named locked", "gpufw: locked:" in err, True)
    check("the wait is bounded by the named limit", LOCK_WAIT_SECONDS <= waited < LOCK_WAIT_SECONDS + SLOW_SECONDS, True)
    # released in time: the fetch goes on
    release = threading.Timer(LOCK_RELEASE_SECONDS, lambda: fcntl.flock(holder, fcntl.LOCK_UN))
    release.start()
    installation.FETCH_TOTAL_SECONDS, installation.FETCH_STALL_SECONDS = START_TOTAL, START_STALL
    good = os.path.join(t, "good.sh")
    script(good, 'cp "%s/${1##*/}" "$2"\n' % SOURCE_DIR)
    rc, out, err = run(base + ["--root", root4, "--fetcher", good, "fetch"])
    check("a lock released within the wait lets the fetch go on", rc, G.EXIT_OK)
    release.join()
    holder.close()

    # a lock the filesystem cannot give is not contention: it fails at once, named write-failed
    real_flock = fcntl.flock

    def no_locks(fd, op):
        raise OSError(errno.ENOLCK, os.strerror(errno.ENOLCK))
    fcntl.flock = no_locks
    started = time.monotonic()
    rc, out, err = run(base + ["--root", os.path.join(t, "r9"), "--fetcher", good, "fetch"])
    fcntl.flock = real_flock
    check("a locking error is reported at once, not after the wait", time.monotonic() - started < LOCK_WAIT_SECONDS, True)
    check("a locking error is write-failed, not locked", ("locked" in err, "write-failed" in err or "cannot lock" in err), (False, True))

    # the directory replaced by a symbolic link while the run waited for the lock is refused after the wait
    root7 = os.path.join(t, "r10")
    dest7 = os.path.join(root7, "amdgpu")
    elsewhere = os.path.join(t, "elsewhere")
    os.makedirs(dest7)
    os.makedirs(elsewhere)
    holder7 = open(os.path.join(dest7, installation.LOCK_NAME), "a")
    fcntl.flock(holder7, fcntl.LOCK_EX)

    def swap():
        os.rename(dest7, dest7 + ".old")
        os.symlink(elsewhere, dest7)
        fcntl.flock(holder7, fcntl.LOCK_UN)
    swapper = threading.Timer(LOCK_RELEASE_SECONDS, swap)
    swapper.start()
    rc, out, err = run(base + ["--root", root7, "--fetcher", good, "fetch"])
    swapper.join()
    holder7.close()
    check("a directory swapped for a link during the lock wait is refused", (rc, "symbolic link" in err), (common.EXIT_FAILED, True))
    check("nothing was written through the link", os.listdir(elsewhere), [])

    # fetch(1) is the absolute one, never the first on PATH, whoever runs it
    stub = os.path.join(t, "bin")
    os.makedirs(stub)
    marker = os.path.join(t, "path-fetch-ran")
    script(os.path.join(stub, "fetch"), 'touch "%s"\nexit 1\n' % marker)
    program = os.path.join(t, "program.sh")
    script(program, 'echo "$@" > "%s/args"\nexit 1\n' % t)
    transfer.FETCH_PROGRAM_ABSOLUTE = program
    os.environ["PATH"] = stub + os.pathsep + os.environ["PATH"]
    rc, out, err = run(base + ["--root", os.path.join(t, "r5"), "fetch"])
    check("the fetch program is the absolute one, not the one on PATH", os.path.exists(marker), False)
    check("the absolute program was run with the timeout", "-T %d" % common.TIMEOUT_DEFAULT in open(os.path.join(t, "args")).read(), True)
    # IPv6 that never answers: after one timeout the rest of the run asks for IPv4
    v4log = os.path.join(t, "v4log")
    v4 = os.path.join(t, "v4.sh")
    script(v4, 'echo "$@" >> "%s"\nfor a in "$@"; do [ "$prev" = -o ] && dest=$a; prev=$a; last=$a; done\ncase " $* " in *" -4 "*) cp "%s/${last##*/}" "$dest" ;; *) sleep 2; exit 1 ;; esac\n' % (v4log, SOURCE_DIR))
    one = os.path.join(t, "one.conf")
    open(one, "w").write("timeout=1\n")
    transfer.FETCH_PROGRAM_ABSOLUTE = v4
    rc, out, err = run(["--manifest", FIXTURE_MANIFEST, "--config", one, "--set", "strix", "--json", "--root", os.path.join(t, "r13"), "fetch"])
    lines = open(v4log).read().splitlines()
    check("after an IPv6 timeout the fetch goes on with IPv4 and succeeds", rc, G.EXIT_OK)
    check("only the first transfer waited for IPv6", sum(1 for l in lines if " -4 " not in " %s " % l), 1)
    check("every later transfer asked for IPv4", sum(1 for l in lines if " -4 " in " %s " % l), FAILING_FILES)
    transfer.FETCH_PROGRAM_ABSOLUTE = START_PROGRAM
    del transfer.IPV4_ONLY[:]
    # the real fetch(1) does the fallback itself: after the wait it succeeds over IPv4. The first transfer of the run
    # took the whole timeout, so the rest ask for IPv4 from the start and do not wait again
    selflog = os.path.join(t, "selflog")
    selfv4 = os.path.join(t, "selfv4.sh")
    script(selfv4, 'echo "$@" >> "%s"\nfor a in "$@"; do [ "$prev" = -o ] && dest=$a; prev=$a; last=$a; done\ncase " $* " in *" -4 "*) ;; *) sleep 2.5 ;; esac\ncp "%s/${last##*/}" "$dest"\n' % (selflog, SOURCE_DIR))
    transfer.FETCH_PROGRAM_ABSOLUTE = selfv4
    two = os.path.join(t, "two.conf")
    open(two, "w").write("timeout=2\n")   # the stand-in waits 2.5 s: longer than the timeout, within the run limit of fetch(1)
    rc, out, err = run(["--manifest", FIXTURE_MANIFEST, "--config", two, "--set", "strix", "--json", "--root", os.path.join(t, "r14"), "fetch"])
    lines = open(selflog).read().splitlines()
    check("a fetch(1) that falls back by itself and succeeds: the run succeeds", rc, G.EXIT_OK)
    check("only the first transfer of the run waited for IPv6", sum(1 for l in lines if " -4 " not in " %s " % l), 1)
    del transfer.IPV4_ONLY[:]
    transfer.FETCH_PROGRAM_ABSOLUTE = program
    # an IPv6-only host: the first transfer waits and succeeds, IPv4 then fails: the next transfers go back to no flag
    v6log = os.path.join(t, "v6log")
    v6only = os.path.join(t, "v6only.sh")
    script(v6only, 'echo "$@" >> "%s"\nfor a in "$@"; do [ "$prev" = -o ] && dest=$a; prev=$a; last=$a; done\ncase " $* " in *" -4 "*) exit 1 ;; esac\n[ -s "%s" ] && [ "$(wc -l < "%s")" -gt 1 ] || sleep 2.5\ncp "%s/${last##*/}" "$dest"\n' % (v6log, v6log, v6log, SOURCE_DIR))
    transfer.FETCH_PROGRAM_ABSOLUTE = v6only
    rc, out, err = run(["--manifest", FIXTURE_MANIFEST, "--config", two, "--set", "strix", "--json", "--root", os.path.join(t, "r15"), "fetch"])
    check("an IPv6-only host: the run still succeeds after the flag failed", rc, G.EXIT_OK)
    check("an IPv6-only host: every file was fetched", out.count('"action": "placed"'), FAILING_FILES)
    calls6 = open(v6log).read().splitlines()
    check("an IPv6-only host: the IPv4 flag was tried and failed", any(" -4 " in " %s " % l for l in calls6), True)
    check("an IPv6-only host: the transfers after the failed flag go back to no flag", " -4 " in " %s " % calls6[-1], False)
    check("an IPv6-only host: the flag is dropped when that works", transfer.IPV4_ONLY, [])
    del transfer.IPV4_ONLY[:]
    transfer.FETCH_PROGRAM_ABSOLUTE = program
    conf = os.path.join(t, "seven.conf")
    open(conf, "w").write("timeout=7\n")
    script(program, 'echo "$@" > "%s/args7"\nexit 1\n' % t)
    run(["--manifest", FIXTURE_MANIFEST, "--config", conf, "--set", "strix", "--json", "--root", os.path.join(t, "r8"), "fetch"])
    check("the timeout of gpufw.conf reaches the transfer", "-T 7 " in open(os.path.join(t, "args7")).read(), True)
    script(program, 'echo "fetch: x: Not Found" >&2\nexit 1\n')
    rc, out, err = run(base + ["--root", os.path.join(t, "r6"), "fetch"])
    check("a 404 from fetch(1) is source-missing", out.count('"reason": "source-missing"') >= 1, True)
    script(program, 'echo "fetch: connection refused" >&2\nexit 1\n')
    rc, out, err = run(base + ["--root", os.path.join(t, "r7"), "fetch"])
    check("a refused connection is fetch-failed", out.count('"reason": "fetch-failed"') >= 1, True)

sys.exit(1 if fails else 0)
