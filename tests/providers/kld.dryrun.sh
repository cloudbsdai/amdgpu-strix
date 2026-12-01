# shellcheck shell=sh
# kld provider (dry run): says what it would load, loads nothing.
kld_load() { say "dry run: would kldload amdgpu"; return 0; }
