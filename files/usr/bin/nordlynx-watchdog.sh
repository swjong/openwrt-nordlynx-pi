#!/bin/sh
TAG=nordlynx-wd
COOL=120
GRACE=90
NTP_WAIT=600
HS_MAX=180
PING_FAILS=3
STATE=/var/run/nordlynx-wd
mkdir -p "$STATE" /var/state
log() { logger -t "$TAG" "$*"; }
uptime_s() { cut -d. -f1 /proc/uptime; }
cooldown_ok() {
  now=$(date +%s)
  f=$STATE/$1.last
  if [ -f "$f" ]; then
    last=$(cat "$f" 2>/dev/null || echo 0)
    [ $((now - last)) -ge $COOL ] || return 1
  fi
  return 0
}
mark_cool() { date +%s > "$STATE/$1.last"; }
carrier() { cat /sys/class/net/eth0/carrier 2>/dev/null || echo 0; }
wan_up() { ifstatus wan 2>/dev/null | grep -q '"up": true'; }
nord_up() { ifstatus nordlynx 2>/dev/null | grep -q '"up": true'; }
hs_age() {
  hs=$(wg show nordlynx latest-handshakes 2>/dev/null | awk 'NR==1 {print $2}')
  if [ -z "$hs" ] || [ "$hs" = 0 ]; then echo 99999; return; fi
  now=$(date +%s)
  echo $((now - hs))
}
up=$(uptime_s)
action=none
wan=false
nord=false
carrier_v=$(carrier)
ntp=n
ping=skip
age=na
[ -f /var/state/nordlynx-ntp-synced ] && ntp=y
wan_up && wan=true
nord_up && nord=true
if [ "$up" -lt "$GRACE" ]; then
  log "check: wan=$wan carrier=$carrier_v nord=$nord hs_age=na ping=skip ntp=$ntp up=${up}s action=boot-grace"
  exit 0
fi
if [ "$wan" != true ] || [ "$carrier_v" != 1 ]; then
  action=wait-wan
  if cooldown_ok wan; then
    ifup wan >/dev/null 2>&1 || true
    mark_cool wan
    action=ifup-wan+wait-wan
  fi
  log "check: wan=$wan carrier=$carrier_v nord=$nord hs_age=na ping=skip ntp=$ntp up=${up}s action=$action"
  exit 0
fi
if [ "$ntp" != y ] && [ "$up" -lt "$NTP_WAIT" ]; then
  log "check: wan=$wan carrier=$carrier_v nord=$nord hs_age=na ping=skip ntp=$ntp up=${up}s action=wait-ntp"
  exit 0
fi
key=$(uci -q get network.nordlynx.private_key || true)
if [ -z "$key" ]; then
  log "check: wan=$wan carrier=$carrier_v nord=$nord hs_age=na ping=skip ntp=$ntp up=${up}s action=no-key"
  exit 0
fi
age=$(hs_age)
if ping -I nordlynx -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
  ping=ok
  echo 0 > "$STATE/pingfail"
else
  ping=fail
  n=$(cat "$STATE/pingfail" 2>/dev/null || echo 0)
  echo $((n + 1)) > "$STATE/pingfail"
fi
fails=$(cat "$STATE/pingfail" 2>/dev/null || echo 0)
need=0
[ "$nord" != true ] && need=1
[ "$age" -gt "$HS_MAX" ] && need=1
[ "$fails" -ge "$PING_FAILS" ] && need=1
if [ "$need" = 1 ]; then
  if cooldown_ok nord; then
    dis=$(uci -q get network.nordlynx.disabled || true)
    if [ "$dis" = 1 ]; then
      uci set network.nordlynx.disabled=0
      uci commit network
    fi
    ifup nordlynx >/dev/null 2>&1 || true
    mark_cool nord
    echo 0 > "$STATE/pingfail"
    action=ifup-nord
  else
    action=cooldown
  fi
fi
log "check: wan=$wan carrier=$carrier_v nord=$nord hs_age=${age}s ping=$ping ntp=$ntp up=${up}s action=$action"
