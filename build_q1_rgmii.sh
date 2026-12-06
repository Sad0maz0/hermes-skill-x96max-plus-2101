#!/bin/bash
# ============================================================================
# build_q1_rgmii.sh — автоматическая сборка гибридного DTB для X96 Max Plus 2101W
# (JL2101 внешний PHY на базе работающего Q1)
#
# Использование:  на самой приставке  bash build_q1_rgmii.sh
# Результат:  /boot/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb
#              + установка строки FDT в /boot/uEnv.txt (с бэкапом)
#
# Требуется: device-tree-compiler (apt install -y device-tree-compiler)
# OS: Armbian (ophub) trixie/bookworm, можно и локальный Linux с dtc
# ============================================================================
set -e

Q1_SRC="${1:-/boot/dtb/amlogic/meson-sm1-x96-max-plus-q1.dtb}"
OUT="${2:-/boot/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb}"
UENV="${3:-/boot/uEnv.txt}"

echo "==> [1/4] Проверка dtc"
command -v dtc >/dev/null || { echo "Нет dtc. Установи: apt install -y device-tree-compiler"; exit 1; }

echo "==> [2/4] Декомпиляция Q1-DTB ($Q1_SRC)"
test -f "$Q1_SRC" || { echo "Нет исходного DTB: $Q1_SRC"; exit 1; }
dtc -q -I dtb -O dts -o /tmp/q1.dts "$Q1_SRC"

echo "==> [3/4] Поиск phandle-узлов в Q1"
# eth_pins / eth_rgmii_pins / bank@40 / interrupt-controller@f080 — ищем по имени узла
ETH=$(awk '/^[[:space:]]+eth \{/{found=1} found{ if ($0 ~ /phandle = <0x/) {print $3; exit} }' /tmp/q1.dts)
ETHR=$(awk '/^[[:space:]]+eth-rgmii \{/{found=1} found{ if ($0 ~ /phandle = <0x/) {print $3; exit} }' /tmp/q1.dts)
BANK=$(awk '/bank@40 \{/{found=1} found{ if ($0 ~ /phandle = <0x/) {print $3; exit} }' /tmp/q1.dts)
INTCP=$(awk '/interrupt-controller@f080 \{/{found=1} found{ if ($0 ~ /phandle = <0x/) {print $3; exit} }' /tmp/q1.dts)
echo "    eth=$ETH eth-rgmii=$ETHR bank@40=$BANK gpio_intc=$INTCP"
[ -z "$ETH" ] && { echo "ОШИБКА: не найден узел eth в Q1"; exit 1; }
[ -z "$BANK" ] && { echo "ОШИБКА: не найден bank@40 в Q1"; exit 1; }

echo "==> [4/4] Патч и сборка"
python3 - "$ETH" "$ETHR" "$BANK" "$INTCP" <<'PYEOF'
import sys, re
eth, ethr, bank, intcp = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
t = open('/tmp/q1.dts').read()

old_eth = """\t\t\tphy-handle = <0x07>;
\t\t\tphy-mode = "rmii";
\t\t\tphandle = <0x54>;"""
new_eth = f"""\t\t\tpinctrl-names = "default";
\t\t\tpinctrl-0 = <{eth} {ethr}>;
\t\t\tphy-handle = <0x200>;
\t\t\tphy-mode = "rgmii";
\t\t\tamlogic,tx-delay-ns = <0x02>;
\t\t\tsnps,aal;
\t\t\tsnps,rxpbl = <0x08>;
\t\t\tsnps,txpbl = <0x08>;
\t\t\tphandle = <0x54>;"""
assert old_eth in t, "блок ethernet@ff3f0000 не найден"
t = t.replace(old_eth, new_eth, 1)

old_mdio = """\t\t\t\tmdio@0 {
\t\t\t\t\treg = <0x00>;
\t\t\t\t\t#address-cells = <0x01>;
\t\t\t\t\t#size-cells = <0x00>;
\t\t\t\t\tphandle = <0xde>;
\t\t\t\t};"""
new_mdio = f"""\t\t\t\tmdio@0 {{
\t\t\t\t\treg = <0x00>;
\t\t\t\t\t#address-cells = <0x01>;
\t\t\t\t\t#size-cells = <0x00>;
\t\t\t\t\tphandle = <0xde>;

\t\t\t\t\tethernet-phy@0 {{
\t\t\t\t\t\treg = <0x00>;
\t\t\t\t\t\tmax-speed = <0x3e8>;
\t\t\t\t\t\treset-assert-us = <0x7530>;
\t\t\t\t\t\treset-deassert-us = <0x13880>;
\t\t\t\t\t\treset-gpios = <{bank} 0x0f 0x07>;
\t\t\t\t\t\tinterrupt-parent = <{intcp}>;
\t\t\t\t\t\tinterrupts = <0x1a 0x08>;
\t\t\t\t\t\tphandle = <0x200>;
\t\t\t\t\t}};
\t\t\t\t}};"""
assert old_mdio in t, "блок mdio@0 не найден"
t = t.replace(old_mdio, new_mdio, 1)

open('/tmp/q1rgmii.dts','w').write(t)
print("    dts готов")
PYEOF

dtc -q -I dts -O dtb -o "$OUT" /tmp/q1rgmii.dts
echo "==> Готово: $OUT"

echo "==> Обновляю uEnv.txt (бэкап -> $UENV.bak-rgmii)"
if [ -f "$UENV" ]; then cp "$UENV" "$UENV.bak-rgmii"; fi
if grep -q '^FDT=' "$UENV"; then
  sed -i "s|^FDT=.*|FDT=/dtb/amlogic/$(basename "$OUT")|" "$UENV"
else
  echo "FDT=/dtb/amlogic/$(basename "$OUT")" >> "$UENV"
fi
grep '^FDT=' "$UENV"
sync
echo "==> Готово! Перезагрузи:  reboot"
echo "    После ребута проверь: dmesg | grep -iE 'eth0: PHY|Link is Up'"