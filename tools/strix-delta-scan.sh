#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
#
# strix-delta-scan.sh - walk the shared scope manifest over two amdgpu source
# trees and rank the files that differ, by changed-line count.
#
# Part of the backport scan. Reading tool: it changes nothing, it
# only reads two trees and prints a table.
#
# Usage:
#   strix-delta-scan.sh <treeA> <treeB> [scope-manifest]
#
#   treeA, treeB  directories that each contain drivers/gpu/drm/amd/...
#                 (a FreeBSD drm-kmod checkout, or an upstream Linux tree
#                 exported with `git archive <ref> drivers/gpu/drm/amd`).
#   scope-manifest
#                 optional path to the scope manifest. Defaults to
#                 scope.manifest next to this script.
#
# Output: one line per differing file, "<changed-lines> <path>", sorted by
# changed-line count descending. A file present only in treeA is reported as
# "ONLY-A <path>" and one present only in treeB as "ONLY-B <path>". Both trees
# are enumerated, so a file added by treeB is not missed.
#
# SPDX-License-Identifier: BSD-2-Clause

set -eu

if [ $# -lt 2 ]; then
	echo "usage: $0 <treeA> <treeB> [scope-manifest]" >&2
	exit 2
fi

TREE_A=$1
TREE_B=$2
ROOT=drivers/gpu/drm/amd

here=$(dirname "$0")
SCOPE=${3:-"$here/scope.manifest"}

if [ ! -f "$SCOPE" ]; then
	echo "$0: scope manifest not found: $SCOPE; pass it as the third argument or keep scope.manifest next to this script" >&2
	exit 2
fi

for tree in "$TREE_A" "$TREE_B"; do
	if [ ! -d "$tree/$ROOT" ]; then
		echo "$0: $tree does not contain $ROOT" >&2
		exit 2
	fi
done

# Enumerate the scope over one tree.
# The manifest lists paths relative to $ROOT. An entry may be a file, a
# directory, or a glob (a trailing or embedded '*'). A directory contributes
# every file under it. An entry starting with '-' excludes matches.
scope_files() {
	tree=$1
	base="$tree/$ROOT"

	# Drop anything the exclusion entries match.
	while read -r entry; do
		case "$entry" in
		'-'*) entry=${entry#-} ;;
		*) continue ;;
		esac
		for match in "$base"/$entry; do
			[ -e "$match" ] || continue
			if [ -d "$match" ]; then
				find "$match" -type f
			else
				echo "$match"
			fi
		done
	done < "$SCOPE" | sed "s|^$base/||" | sort -u > "$TMPD/excluded"

	# Re-expand the includes and filter.
	while read -r entry; do
		case "$entry" in
		''|'#'*|'-'*) continue ;;
		esac
		case "$entry" in
		*'*')
			for match in "$base"/$entry; do
				[ -e "$match" ] || continue
				if [ -d "$match" ]; then
					find "$match" -type f
				else
					echo "$match"
				fi
			done
			;;
		*)
			if [ -d "$base/$entry" ]; then
				find "$base/$entry" -type f
			elif [ -f "$base/$entry" ]; then
				echo "$base/$entry"
			fi
			;;
		esac
	done < "$SCOPE" | sed "s|^$base/||" | grep -v -x -F -f "$TMPD/excluded" 2>/dev/null || true
}

# Collect the union of both trees' scope files, keyed by the relative path.
# A temp directory holds the scratch lists; TMPDIR decides where it goes.
TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT INT TERM

scope_files "$TREE_A" > "$TMPD/a"
scope_files "$TREE_B" > "$TMPD/b"
cat "$TMPD/a" "$TMPD/b" | sort -u > "$TMPD/union"

while read -r rel; do
	[ -n "$rel" ] || continue
	file_a="$TREE_A/$ROOT/$rel"
	file_b="$TREE_B/$ROOT/$rel"
	if [ ! -f "$file_a" ]; then
		echo "ONLY-B $ROOT/$rel"
		continue
	fi
	if [ ! -f "$file_b" ]; then
		echo "ONLY-A $ROOT/$rel"
		continue
	fi
	if cmp -s "$file_a" "$file_b"; then
		continue
	fi
	changed=$(diff -u "$file_a" "$file_b" | grep -c '^[+-][^+-]' || true)
	echo "$changed $ROOT/$rel"
done < "$TMPD/union" | sort -rn
