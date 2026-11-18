# Resolute's lightdm-session wrapper never converts the greeter language
# (GDM_LANG, from AccountsService) to LANG, so the desktop ignores the Language
# Support choice. Fix it here. Gate on Resolute so other releases (e.g. jammy,
# which already handle this themselves) keep their existing behaviour; on
# non-graphical shells GDM_LANG is unset and nothing changes.
if [ -f /etc/os-release ]; then
	. /etc/os-release
fi
if [ "${VERSION_CODENAME:-}" = "resolute" ] && [ -n "${GDM_LANG:-}" ]; then
	_opi_locale="${GDM_LANG%%:*}"
	case "${_opi_locale}" in
		C|POSIX|*.*) ;;
		en) _opi_locale="en_US.UTF-8" ;;
		*@*) _opi_locale="${_opi_locale%@*}.UTF-8@${_opi_locale#*@}" ;;
		*) _opi_locale="${_opi_locale}.UTF-8" ;;
	esac
	export LANG="${_opi_locale}"
	export LANGUAGE="${GDM_LANG}"
	unset LC_ALL
	unset LC_MESSAGES
	unset _opi_locale
else
	# Legacy: keep the original perl-locale fallback for other releases/consoles.
	export LC_ALL=$LANG
fi
