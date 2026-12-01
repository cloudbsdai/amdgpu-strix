# shellcheck shell=sh
# id provider: STRIX_UID stands in for the uid.
id_uid() { printf '%s\n' "${STRIX_UID:-1001}"; }
