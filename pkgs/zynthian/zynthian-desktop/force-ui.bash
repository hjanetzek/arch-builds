# zynthian-desktop --ui qt|tk (zynthian-desktop-qt): read through BASH_ENV by zynthian-ui's
# launcher (/usr/share/zynthian/zynthian-ui/desktop/zynthian_desktop.sh) when it starts. That
# launcher sources the user's config files (zynthian_envars.sh, zynthian_custom_config.sh) in each
# UI start's subshell, after the environment, and then runs start_ui, which picks
# zynthian_qt_main.py when ZYNTHIAN_UI=qt. A DEBUG trap, inherited by functions and subshells
# (functrace), sets ZYNTHIAN_UI to the forced UI before each command of start_ui: after the config
# files, so a ZYNTHIAN_UI=tk there doesn't win. BASH_ENV is removed at once: the launcher's
# children (zynthian, its engines, their scripts) don't read this file.
unset BASH_ENV
if [ -n "${ZYNTHIAN_DESKTOP_FORCE_UI:-}" ]; then
	set -o functrace
	trap '[[ ${FUNCNAME[0]:-} == start_ui ]] && ZYNTHIAN_UI=$ZYNTHIAN_DESKTOP_FORCE_UI' DEBUG
fi
