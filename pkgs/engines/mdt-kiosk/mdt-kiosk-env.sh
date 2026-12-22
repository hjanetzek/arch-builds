# mdt-kiosk: the session's settings, sourced by mdt-session and mdt-kiosk-root: the device
# package's defaults (/usr/lib/mdt-kiosk/conf.d/*.conf), then the machine's (/etc/default/mdt-kiosk).
# Everything set here is exported (the hooks and MDT see it).
set -a
for _f in /usr/lib/mdt-kiosk/conf.d/*.conf /etc/default/mdt-kiosk; do
	[ -f "$_f" ] && . "$_f"
done
unset _f
set +a
