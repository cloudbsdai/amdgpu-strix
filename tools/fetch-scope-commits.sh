#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
#
# fetch-scope-commits.sh - list upstream Linux commit subjects that touch the
# Strix-relevant amdgpu paths, in a date window.
#
# Part of the backport scan. Reading tool.
#
# Usage:
#   fetch-scope-commits.sh <since> <until> [output-file]
#
#   since, until   ISO-8601 timestamps bounding the window, e.g.
#                   2025-03-25T00:00:00Z 2026-12-01T00:00:00Z
#   output-file    optional file to write (default: stdout)
#
# The scope comes from the shared scope manifest, so this tool and
# strix-delta-scan.sh always cover the same paths.
#
# Output: one line per commit, "<sha12> <date> <matched-paths> <subject>",
# sorted by SHA. A commit that touches several scoped paths is one line with
# all of its paths listed, so the line count is the commit count.
#
# The output file is replaced atomically and only on success: if the API call
# fails the old file is left untouched and the tool exits nonzero.
#
# SPDX-License-Identifier: BSD-2-Clause

set -eu

if [ $# -lt 2 ]; then
	echo "usage: $0 <since> <until> [output-file]  (e.g. $0 2025-03-25T00:00:00Z 2026-12-01T00:00:00Z out.txt)" >&2
	exit 2
fi

SINCE=$1
UNTIL=$2
OUT=${3:-/dev/stdout}

here=$(dirname "$0")
SCOPE="$here/scope.manifest"

if [ ! -f "$SCOPE" ]; then
	echo "$0: scope manifest not found: $SCOPE; keep scope.manifest next to this script" >&2
	exit 2
fi

if ! command -v gh >/dev/null 2>&1; then
	echo "$0: gh is required; install it and run 'gh auth status'." >&2
	exit 2
fi

TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT INT TERM
RAW="$TMPD/raw"
: > "$RAW"

# Query each scoped path into its own file, then merge by SHA.
# --paginate walks every page, so a path with more than 100 commits in the
# window is not silently truncated.
# A path that is a file in the tree is queried as a file; a directory is
# queried as a directory, which the API expands to the files under it.
while read -r entry; do
	case "$entry" in
	''|'#'*) continue ;;
	esac
	case "$entry" in
	'-'*) continue ;;
	esac
	# A trailing "/*" means the subtree: the API takes the directory itself.
	entry=${entry%/\*}
	path="drivers/gpu/drm/amd/$entry"
	case "$path" in
	*'*')
		echo "$0: skipping glob entry '$entry' (only trailing /* is supported)" >&2
		continue ;;
	esac
	url="repos/torvalds/linux/commits?path=$path&since=$SINCE&until=$UNTIL&per_page=100"
	one="$TMPD/one"
	if ! gh api --paginate "$url" \
		--jq '.[] | "\(.sha[0:12]) \(.commit.author.date[0:10]) \(.commit.message|split("\n")[0])"' \
		> "$one" 2> "$TMPD/err"; then
		echo "$0: gh api failed for $path" >&2
		sed 's/^/  /' "$TMPD/err" >&2 || true
		echo "  check 'gh auth status', or retry after the GitHub API rate limit resets" >&2
		exit 1
	fi
	sed "s|^|$path |" "$one" >> "$RAW"
done < "$SCOPE"

# Merge the per-path rows by SHA: one line per commit, listing every matched
# scoped path.
awk '{
	sha = $2
	date = $3
	subject = ""
	for (i = 4; i <= NF; i++)
		subject = subject (i > 4 ? " " : "") $i
	paths[sha] = (sha in paths) ? paths[sha] "," $1 : $1
	if (!(sha in seen)) {
		dates[sha] = date
		subjects[sha] = subject
		seen[sha] = 1
	}
}
END {
	for (sha in seen)
		print sha, dates[sha], paths[sha], subjects[sha]
}' "$RAW" | sort > "$TMPD/merged"

if [ "$OUT" = /dev/stdout ]; then
	cat "$TMPD/merged"
else
	# Replace only on success, and atomically.
	mv "$TMPD/merged" "$OUT"
fi
