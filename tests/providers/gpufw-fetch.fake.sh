#!/bin/sh
# Fake fetcher for the gpufw tests: gpufw-fetch.fake.sh URL DEST. Serves the file
# named by the last path part of URL from $FAKE_SRC, so the test controls every
# case by what the source directory holds. The fetcher protocol: exit 0 the file
# is in DEST; exit 2 the source has no such file; any other status the transfer
# failed. FAKE_NET_DOWN=1 makes every transfer fail.
# SPDX-License-Identifier: BSD-2-Clause
url=$1 dest=$2
[ -z "${FAKE_NET_DOWN:-}" ] || { echo "fake: network is down" >&2; exit 1; }
f=$FAKE_SRC/${url##*/}
[ -f "$f" ] || { echo "fake: no such file ${url##*/}" >&2; exit 2; }
cp "$f" "$dest"
