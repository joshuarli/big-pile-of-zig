#!/bin/sh
set -eu
key=${1:-dropbear_host_ed25519}
case "$key" in dropbear_host_ed25519|dropbear_rekey_host_ed25519) ;; *) exit 2 ;; esac
mkdir -p /root/.ssh
chmod 700 /root/.ssh
cp /keys/authorized_keys /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
exec /usr/sbin/dropbear -F -E -m -s -p 22 -r "/keys/$key"
