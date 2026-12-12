#!/bin/sh
# Bring lan back when a wifi reload leaves br-lan without 192.168.8.1.
TAG=lan-bridge-check
ADDR=192.168.8.1/24

exec 9>/var/run/lan-bridge-check.lock
flock -n 9 || exit 0

if ip -4 -o addr show dev br-lan 2>/dev/null | grep -q "inet $ADDR"; then
	exit 0
fi

logger -t "$TAG" "br-lan missing $ADDR; ifdown lan; ifup lan"
ifdown lan
ifup lan
