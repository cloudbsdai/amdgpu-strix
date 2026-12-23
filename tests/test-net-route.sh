#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test-net-route.sh - the real net provider (tools/providers/net.route.sh) against a stand-in route(8): the network
# is up when the kernel has a default route of either family. Nothing touches the real routing table.
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
mkdir -p "${TMPDIR:-$root/tmp}"
W=$(mktemp -d "${TMPDIR:-$root/tmp}/netroute.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
trap 'exit 130' HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
mkdir "$W/bin"
cat > "$W/bin/route" <<'STUB'
#!/bin/sh
# route -n get -inet|-inet6 default: succeeds for the families named in ROUTE_UP (a word list)
# without a family option route(8) asks about IPv4, as FreeBSD does
case " $* " in *" -inet6 "*) _f=inet6 ;; *) _f=inet ;; esac
case " ${ROUTE_UP:-} " in *" $_f "*) exit 0 ;; esac
exit 1
STUB
chmod +x "$W/bin/route"
net() { # net UPFAMILIES: is net_up true with a routing table that has a default route of those families
	ROUTE_UP=$1 PATH="$W/bin:$PATH" sh -c '. "$1"; net_up' _ "$root/tools/providers/net.route.sh"
}
net "inet" && ok ipv4-default-route-is-up || bad ipv4-default-route-is-up
net "inet6" && ok ipv6-only-default-route-is-up || bad ipv6-only-default-route-is-up
net "inet inet6" && ok both-default-routes-are-up || bad both-default-routes-are-up
net "" && bad no-default-route-is-down || ok no-default-route-is-down
ROUTE_UP="inet" PATH="$W/nonexistent:/usr/bin:/bin" sh -c '. "$1"; net_up' _ "$root/tools/providers/net.route.sh" >/dev/null 2>&1 && bad "missing route(8) is down" || ok "missing route(8) is down"
grep -q 'SPDX-License-Identifier' "$root/tools/providers/net.route.sh" && ok provider-has-its-header || bad provider-has-its-header
[ $fail -eq 0 ] && echo "net route: all passed" || echo "net route: some tests failed"
exit $fail
