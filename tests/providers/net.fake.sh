# shellcheck shell=sh
# test provider: the network is up unless STRIX_NET_DOWN is set.
net_up() { [ -z "${STRIX_NET_DOWN:-}" ]; }
