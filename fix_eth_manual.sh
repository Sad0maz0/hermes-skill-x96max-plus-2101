#!/bin/bash
# ============================================================================
# fix_eth_manual.sh — raise the native eth0 (JL2101) and get an IP manually
# For cases where the DTB is already correct (q1-rgmii) but the network
# didn't come up on its own.
#
# Usage:  bash fix_eth_manual.sh
# ============================================================================

echo "==> Raising eth0"
ip link set eth0 up
sleep 3

echo "==> Link status"
cat /sys/class/net/eth0/carrier
ethtool eth0 2>/dev/null | grep -E "Speed|Duplex|Link detected"

echo "==> DHCP via NetworkManager (preferred)"
if systemctl is-active NetworkManager >/dev/null 2>&1; then
  nmcli dev set eth0 managed yes
  # connection — create if missing
  if ! nmcli -t -f NAME,DEVICE con show | grep -qE ':eth0$'; then
    nmcli con add type ethernet ifname eth0 con-name eth0 ipv4.method auto
  fi
  nmcli con up eth0 2>/dev/null || nmcli dev reapply eth0
else
  echo "NetworkManager is not active — trying dhclient/network"
  command -v dhclient >/dev/null && dhclient -v eth0
  command -v systemd-networkd >/dev/null && networkctl up eth0
fi

sleep 2
echo "==> Result"
ip -br addr show eth0
ping -c 2 -I eth0 8.8.8.8 2>&1 | tail -1
