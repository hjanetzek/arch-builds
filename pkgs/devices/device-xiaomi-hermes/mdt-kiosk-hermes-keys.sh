#!/bin/sh
# device-xiaomi-hermes: mdt-kiosk's session hook (/usr/lib/mdt-kiosk/session.d): the phone's keys
# to MDT's control port (hermes-mdt-keys), stopped with the session. Log: /tmp/mdt-keys.log
for p in $(pgrep -u "$(id -u)" -f 'python3 (/usr)?/bin/hermes-mdt-keys'); do kill "$p"; done
exec hermes-mdt-keys >/tmp/mdt-keys.log 2>&1
