#!/bin/sh
# Apply this tree to a freshly flashed OpenWrt Pi 4. Run on the Pi as root.
set -eu

if [ "${1:-}" != "--yes" ]; then
  echo "This replaces network, firewall, dhcp, wireless, and system." >&2
  echo "Run: sh install.sh --yes" >&2
  exit 1
fi

if [ "$(id -u)" != 0 ]; then
  echo "Run as root on the OpenWrt Pi." >&2
  exit 1
fi

if [ ! -f /etc/openwrt_release ]; then
  echo "This is not an OpenWrt system." >&2
  exit 1
fi

cd "$(dirname "$0")"

existing=$(uci -q get network.nordlynx.private_key || true)
if [ -n "$existing" ] && [ "${FORCE:-}" != 1 ]; then
  echo "nordlynx already has a private key. Refusing to overwrite it." >&2
  echo "FORCE=1 sh install.sh --yes resets that interface. Do that only on purpose." >&2
  exit 1
fi

copy_file() {
  src=$1
  dst=$2
  mode=$3
  mkdir -p "$(dirname "$dst")"
  cp "$src" "$dst"
  chmod "$mode" "$dst"
}

copy_file files/usr/bin/nordlynx-watchdog.sh /usr/bin/nordlynx-watchdog.sh 755
copy_file files/usr/bin/lan-bridge-check.sh /usr/bin/lan-bridge-check.sh 755
copy_file files/usr/bin/nordlynx-apply-conf.sh /usr/bin/nordlynx-apply-conf.sh 755
copy_file files/etc/hotplug.d/ntp/30-nordlynx /etc/hotplug.d/ntp/30-nordlynx 755
copy_file files/etc/config/network /etc/config/network 644
copy_file files/etc/config/firewall /etc/config/firewall 644
copy_file files/etc/config/dhcp /etc/config/dhcp 644
copy_file files/etc/config/wireless /etc/config/wireless 644
copy_file files/etc/config/system /etc/config/system 644

if [ -n "${RADIO_PATH:-}" ]; then
  uci set wireless.radio0.path="$RADIO_PATH"
  uci commit wireless
fi

mkdir -p /root/log /var/state /etc/crontabs
touch /etc/crontabs/root
if ! grep -q '/usr/bin/nordlynx-watchdog.sh' /etc/crontabs/root 2>/dev/null; then
  echo '* * * * * /usr/bin/nordlynx-watchdog.sh' >> /etc/crontabs/root
fi
if ! grep -q '/usr/bin/lan-bridge-check.sh' /etc/crontabs/root 2>/dev/null; then
  echo '* * * * * /usr/bin/lan-bridge-check.sh' >> /etc/crontabs/root
fi
/etc/init.d/cron enable
/etc/init.d/cron restart || true

if [ ! -f /etc/sysupgrade.conf ]; then
  printf '%s\n' '## Files preserved across sysupgrade' > /etc/sysupgrade.conf
fi
while IFS= read -r line; do
  [ -n "$line" ] || continue
  case "$line" in
    \#*) continue ;;
  esac
  if ! grep -qxF "$line" /etc/sysupgrade.conf 2>/dev/null; then
    printf '%s\n' "$line" >> /etc/sysupgrade.conf
  fi
done < files/sysupgrade.append

packages_ok=0
if command -v apk >/dev/null 2>&1; then
  if apk update && apk add kmod-wireguard wireguard-tools luci-proto-wireguard; then
    packages_ok=1
  fi
elif command -v opkg >/dev/null 2>&1; then
  if opkg update && opkg install kmod-wireguard wireguard-tools luci-proto-wireguard; then
    packages_ok=1
  fi
fi

cat > /root/nordlynx-next.txt << 'EOF'
1. Plug the Pi Ethernet port into the home router. eth0 is WAN DHCP.
2. Join Wi-Fi OpenWrt-Pi. The shipped password is change-me-before-use.
   Set your own before you trust it:
     uci set wireless.default_radio0.key='your-own-psk'
     uci commit wireless
     wifi reload
3. If WireGuard packages are still missing, run sh install.sh --yes again after WAN is up.
4. Copy your Nord manual WireGuard config to the Pi and run:
     nordlynx-apply-conf.sh /tmp/nord.conf
   Delete that file afterwards. Do not commit it.
5. Set a root password: passwd
LAN clients stay offline until step 4. That is the kill-switch.
EOF

echo "Files installed."
if [ "$packages_ok" = 1 ]; then
  echo "WireGuard packages are installed."
else
  echo "WireGuard packages are not installed yet."
  echo "Plug eth0 into the home router so the Pi has WAN, then run sh install.sh --yes again."
fi
echo "Wi-Fi SSID: OpenWrt-Pi"
echo "Wi-Fi password placeholder: change-me-before-use"
echo "Change that password. Anyone can read it in this project."
echo "Reloading network. An Ethernet session to the Pi LAN will drop."

uci commit
/etc/init.d/network reload || true
/etc/init.d/firewall reload || true
/etc/init.d/dnsmasq restart || true
wifi reload || wifi up || true
