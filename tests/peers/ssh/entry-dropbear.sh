#!/bin/sh
set -eu
mkdir -p /root/.ssh
chmod 700 /root/.ssh
cp /keys/authorized_keys /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
exec /usr/sbin/dropbear -F -E -m -s -p 22 -r /keys/dropbear_host_ed25519
