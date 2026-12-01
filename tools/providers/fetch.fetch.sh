# shellcheck shell=sh
# fetch provider: fetch(1). https:// and file:// only. The download is capped
# by capped_fetch (lib/archive.sh), so a hostile server cannot fill the disk.
# Returns 0, or 1 when the transfer failed or was cut off by the cap.
fetch_url() { # fetch_url URL DEST MAXBYTES
	capped_fetch "$1" "$2" "$3"
}
