# OpenWrt NordLynx Pi

A Raspberry Pi 4 running OpenWrt 25.12.6 as a Wi-Fi router. The Ethernet port is the WAN. Clients on the Pi's Wi-Fi use a NordLynx (WireGuard) tunnel, or they have no internet.

This repository does not contain a Nord account, a WireGuard private key, a server public key, or a server name. You supply those from your own Nord manual WireGuard config after the Pi is installed.

## What you get

- WAN: `eth0`, DHCP, peer DNS ignored
- LAN: Wi-Fi only, `br-lan` at `192.168.8.1/24` (SSID `OpenWrt-Pi`)
- Kill-switch: LAN may forward only to `nordlynx`. LAN to WAN is rejected. LAN traffic uses routing table 100, whose default is the tunnel, with an unreachable default at metric 4000 so it cannot fall through to WAN
- Nord DNS `103.86.96.100` and `103.86.99.100` pinned to the tunnel
- IPv6: WAN6 disabled, router advertisements off, DHCPv6 off, LAN IPv6 forwarding rejected
- Watchdog, NTP hotplug, cron, and a sysupgrade file list so those pieces survive a reboot and an upgrade

The tunnel stays down until you install your own Nord config. Until then the kill-switch leaves LAN clients offline. The router's own traffic (package install, NTP, the WireGuard endpoint) uses WAN.

## 1. Flash OpenWrt 25.12.6

Use the Raspberry Pi 4 ext4 factory image:

https://downloads.openwrt.org/releases/25.12.6/targets/bcm27xx/bcm2711/openwrt-25.12.6-bcm27xx-bcm2711-rpi-4-ext4-factory.img.gz

SHA256: `90f6cf7a2fd7e3bf2eab060c7460612be7b43c0c3e075fad01ac80a70a41a917`

The same files are listed on the [firmware selector](https://firmware-selector.openwrt.org/?version=25.12.6&target=bcm27xx/bcm2711&id=rpi-4) under `bcm27xx/bcm2711`, device `rpi-4`.

Write the image to a microSD card with Raspberry Pi Imager (use the custom image) or another image writer. Boot the Pi.

## 2. Copy this project and run the installer

A fresh image serves LAN on the Ethernet port at `192.168.1.1`, with Wi-Fi off and no root password. Connect a computer to the Pi's Ethernet port. Do not plug the Pi into the home router yet.

```sh
scp -r openwrt-nordlynx-pi root@192.168.1.1:/root/
ssh root@192.168.1.1
cd /root/openwrt-nordlynx-pi
sh install.sh --yes
```

The installer copies UCI, the watchdog, the NTP hotplug, the credential tool, the cron entry, and the sysupgrade preserve list. It tries to install `kmod-wireguard`, `wireguard-tools`, and `luci-proto-wireguard`. It then reloads the network. That moves `eth0` from LAN to WAN, so the Ethernet SSH session drops.

## 3. Plug into the home router

Move the Ethernet cable to a LAN port on the home router. `eth0` takes a DHCP address from that router.

If the package install failed because the Pi had no WAN yet, join the Wi-Fi and run the installer again:

```sh
ssh root@192.168.8.1
cd /root/openwrt-nordlynx-pi
sh install.sh --yes
```

Set a root password:

```sh
passwd
```

If the home router's own LAN is also `192.168.8.0/24`, WAN and LAN collide. Change the Pi LAN before plugging the cable in.

## 4. Change the Wi-Fi password

The default SSID is **OpenWrt-Pi**.

The config ships with the password `change-me-before-use`. That string is a placeholder in this public repository, not a password to keep. Set your own before you trust the network:

```sh
uci set wireless.default_radio0.key='your-own-psk'
uci commit wireless
wifi reload
```

The placeholder is long enough for WPA2. Yours needs to be 8 to 63 characters. Rejoin the Wi-Fi with the new password.

The radio country in the shipped config is `HK` and the channel is 6. Change `wireless.radio0.country` if the Pi is not in Hong Kong.

## 5. Install your Nord config

In the Nord account, create a manual WireGuard config (NordLynx). It looks like this, with your own values:

```ini
[Interface]
PrivateKey = ...
Address = 10.5.0.2/32

[Peer]
PublicKey = ...
AllowedIPs = 0.0.0.0/0
Endpoint = your-server.example:51820
PersistentKeepalive = 25
```

Copy that file to the Pi and apply it. Do not put it in git.

```sh
scp nord.conf root@192.168.8.1:/tmp/nord.conf
ssh root@192.168.8.1 nordlynx-apply-conf.sh /tmp/nord.conf
```

The tool reads `PrivateKey`, `Address`, `PublicKey`, `Endpoint`, and `PersistentKeepalive`, writes them to the `nordlynx` interface, and brings the tunnel up. It forces LAN traffic to `0.0.0.0/0` through the tunnel. A file under `/tmp` is removed after a successful apply. Delete any other copy yourself.

`route_allowed_ips` stays off, so the Pi itself still reaches the endpoint and NTP via WAN. LAN clients use table 100 only.

Running `install.sh` again after this step refuses to continue, so it does not wipe a key you already installed.

## Check

From a Wi-Fi client, your public address should be the Nord exit, not the home ISP. If the tunnel is down, that client should have no internet. That is the kill-switch.

On the Pi:

```sh
wg show nordlynx
logread -e nordlynx
```

The watchdog runs every minute. It waits out the first 90 seconds of boot, waits for NTP for up to 10 minutes, and restarts the tunnel when the handshake is older than 180 seconds or three tunnel pings fail. It does not touch the tunnel until a private key is set.

`lan-bridge-check.sh` runs every minute too. If `br-lan` is missing `192.168.8.1/24`, it runs `ifdown lan` then `ifup lan`. That covers a wifi reload that leaves the bridge with no address.

## Files

| Path on the Pi | Role |
| --- | --- |
| `/etc/config/network` | WAN, LAN, tunnel, table 100, Nord DNS routes |
| `/etc/config/firewall` | LAN forwards only to nordlynx; LAN to WAN rejected |
| `/etc/config/dhcp` | Nord DNS, IPv6 and router advertisements off |
| `/etc/config/wireless` | SSID `OpenWrt-Pi` |
| `/etc/config/system` | NTP servers |
| `/usr/bin/nordlynx-watchdog.sh` | Tunnel and WAN recovery |
| `/usr/bin/lan-bridge-check.sh` | Restore `192.168.8.1/24` if a wifi reload drops it |
| `/etc/hotplug.d/ntp/30-nordlynx` | Bring the tunnel up after the clock steps |
| `/etc/crontabs/root` | Watchdog and LAN bridge check, each every minute |
| `/usr/bin/nordlynx-apply-conf.sh` | Install your Nord config |
| `/etc/sysupgrade.conf` | Keeps the scripts, cron, and `/root/log/` across an upgrade |

`/etc/config` is already kept by sysupgrade. The extra paths are appended to `/etc/sysupgrade.conf`.
