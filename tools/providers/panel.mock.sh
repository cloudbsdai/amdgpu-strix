# shellcheck shell=sh
# panel provider (mock): STRIX_MOCK_PANEL is lit, dark or unknown.
panel_state() { printf '%s\n' "${STRIX_MOCK_PANEL:-lit}"; }
