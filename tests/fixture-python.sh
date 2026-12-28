# shellcheck shell=sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# Model the python3 metaport's relative link and the interpreter package.
mkdir -p "$T/packages"
cat > "$T/packages/pkg" <<'PKG'
#!/bin/sh
[ "$*" = "-r $STRIX_ROOT query %v python311" ] || exit 1
echo 3.11.0
PKG
printf '#!/bin/sh\ntouch "%s/ran-target"\nexit 1\n' "$T" > "$T/packages/interpreter"
chmod +x "$T/packages/pkg" "$T/packages/interpreter"
export PATH=$T/packages:$PATH
target_python() {
	mkdir -p "$ROOT/usr/local/bin"
	ln -s "$T/packages/interpreter" "$ROOT/usr/local/bin/python3.11"
	ln -s python3.11 "$ROOT/usr/local/bin/python3"
}
