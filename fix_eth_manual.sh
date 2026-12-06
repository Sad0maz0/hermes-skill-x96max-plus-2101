#!/bin/bash
# ============================================================================
# fix_eth_manual.sh — поднять штатный eth0 (JL2101) и получить IP вручную
# Для случаев, когда DTB уже правильный (q1-rgmii), но сеть не поднялась сама.
#
# Использование:  bash fix_eth_manual.sh
# ============================================================================

echo "==> Поднимаю eth0"
ip link set eth0 up
sleep 3

echo "==> Статус линка"
cat /sys/class/net/eth0/carrier
ethtool eth0 2>/dev/null | grep -E "Speed|Duplex|Link detected"

echo "==> DHCP через NetworkManager (предпочтительно)"
if systemctl is-active NetworkManager >/dev/null 2>&1; then
  nmcli dev set eth0 managed yes
  # коннект, если нет — создаём
  if ! nmcli -t -f NAME,DEVICE con show | grep -qE ':eth0$'; then
    nmcli con add type ethernet ifname eth0 con-name eth0 ipv4.method auto
  fi
  nmcli con up eth0 2>/dev/null || nmcli dev reapply eth0
else
  echo "NetworkManager не активен — пробуем dhclient/сеть"
  command -v dhclient >/dev/null && dhclient -v eth0
  command -v systemd-networkd >/dev/null && networkctl up eth0
fi

sleep 2
echo "==> Результат"
ip -br addr show eth0
ping -c 2 -I eth0 8.8.8.8 2>&1 | tail -1