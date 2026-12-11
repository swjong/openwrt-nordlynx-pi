#!/bin/sh
# Apply a Nord manual WireGuard config to the nordlynx interface.
# Usage: nordlynx-apply-conf.sh /path/to/nord.conf
set -eu

CONF=${1:-}
if [ -z "$CONF" ] || [ ! -f "$CONF" ]; then
  echo "Usage: nordlynx-apply-conf.sh /path/to/nord.conf" >&2
  echo "Use a Nord manual WireGuard file from your own account." >&2
  exit 1
fi

if [ "$(id -u)" != 0 ]; then
  echo "Run as root on the OpenWrt Pi." >&2
  exit 1
fi

section=
priv=
addr=
pub=
endpoint=
keep=

while IFS= read -r line || [ -n "$line" ]; do
  trimmed=$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/\r$//')
  case "$trimmed" in
    ''|'#'*|';'*) continue ;;
  esac
  if [ "$trimmed" = "[Interface]" ]; then
    section=interface
    continue
  fi
  if [ "$trimmed" = "[Peer]" ]; then
    section=peer
    continue
  fi
  if printf '%s' "$trimmed" | grep -q '^\[.*\]$'; then
    section=other
    continue
  fi
  key=${trimmed%%=*}
  val=${trimmed#*=}
  key=$(printf '%s' "$key" | sed 's/[[:space:]]//g')
  val=$(printf '%s' "$val" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//')
  case "$section:$key" in
    interface:PrivateKey)
      [ -n "$priv" ] || priv=$val
      ;;
    interface:Address)
      if [ -z "$addr" ]; then
        addr=${val%%,*}
        addr=$(printf '%s' "$addr" | sed 's/[[:space:]]//g')
      fi
      ;;
    peer:PublicKey)
      [ -n "$pub" ] || pub=$val
      ;;
    peer:Endpoint)
      [ -n "$endpoint" ] || endpoint=$val
      ;;
    peer:PersistentKeepalive)
      [ -n "$keep" ] || keep=$val
      ;;
  esac
done < "$CONF"

fail() {
  echo "$1" >&2
  exit 1
}

wg_key() {
  k=$1
  [ "${#k}" -eq 44 ] || return 1
  case "$k" in
    *[!A-Za-z0-9+/=]*) return 1 ;;
  esac
  case "$k" in
    *=) return 0 ;;
  esac
  return 1
}

wg_key "$priv" || fail "PrivateKey is missing or not a WireGuard key."
wg_key "$pub" || fail "PublicKey is missing or not a WireGuard key."

validate_addr() {
  case "$1" in
    */*) ;;
    *) return 1 ;;
  esac
  ip=${1%/*}
  mask=${1#*/}
  case "$mask" in
    [0-9]|[12][0-9]|3[0-2]) ;;
    *) return 1 ;;
  esac
  rest=$ip
  n=0
  while [ -n "$rest" ]; do
    octet=${rest%%.*}
    case "$octet" in
      [0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5]) ;;
      *) return 1 ;;
    esac
    n=$((n + 1))
    if [ "$rest" = "$octet" ]; then
      rest=
    else
      rest=${rest#*.}
    fi
  done
  [ "$n" -eq 4 ]
}

validate_addr "$addr" || fail "Address must be an IPv4 CIDR such as 10.5.0.2/32."

case "$endpoint" in
  *:*) ;;
  *) fail "Endpoint must look like host:51820." ;;
esac
port=${endpoint##*:}
host=${endpoint%:*}
case "$port" in
  ''|*[!0-9]*) fail "Endpoint port is not a number." ;;
esac
case "$host" in
  ''|*[!A-Za-z0-9.-]*) fail "Endpoint host has unexpected characters." ;;
esac

if [ -z "$keep" ]; then
  keep=25
fi
case "$keep" in
  *[!0-9]*) fail "PersistentKeepalive must be a number." ;;
esac

uci -q delete network.nordlynx.disabled || true
uci -q delete network.nordlynx.addresses || true
uci -q delete network.nordpeer.allowed_ips || true

uci batch << EOF
set network.nordlynx.proto='wireguard'
set network.nordlynx.private_key='$priv'
set network.nordlynx.mtu='1420'
add_list network.nordlynx.addresses='$addr'
set network.nordpeer.public_key='$pub'
set network.nordpeer.endpoint_host='$host'
set network.nordpeer.endpoint_port='$port'
set network.nordpeer.persistent_keepalive='$keep'
set network.nordpeer.route_allowed_ips='0'
add_list network.nordpeer.allowed_ips='0.0.0.0/0'
commit network
EOF

ifup nordlynx
echo "nordlynx updated."
echo "Endpoint host: $host"
echo "Endpoint port: $port"
echo "Delete the WireGuard file when you are done. Do not commit it."
case "$CONF" in
  /tmp/*)
    rm -f "$CONF"
    echo "Removed $CONF"
    ;;
esac
