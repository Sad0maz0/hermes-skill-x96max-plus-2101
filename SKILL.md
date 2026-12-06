# X96 Max Plus 2101W — Armbian, починка штатного Ethernet (1 Гбит)

> Проверено вживую (октябрь 2026): Armbian 26.11.0 **trixie** (Debian 13), ядро **6.18.56-ophub**, плата X96 Max Plus **2101W**, LAN-чип **JL2101** (JLSemi, гигабит).
> Результат: **штатный Ethernet 1 Гбит/с работает**, DHCP получает адрес, сеть переживает перезагрузку.

---

## 1. Диагноз: почему «никакой DTB не работает»

Проблема платы 2101W — **разнобой ревизий**. Под этой маркой ходят разные платы:

| PHY (по `phy_id`) | Что это | LAN |
|---|---|---|
| `0x937c4032` | **JL2101** (JLSemi) — внешний PHY, гигабит | ❗ целевой |
| `0x01803301` | Внутренний 100M PHY SoC (Amlogic G12A) | не выведен на RJ45 |
| `0x02430d90` | IP1001M (IC Plus) | 1Г медленный — только 100M |

**Главный подвох:** DTB «Q1» грузится, но задействует только **внутренний** 100M PHY (адрес 8 на `mdio_mux-0.1`) — а RJ45 физически распаян на **внешний** JL2101 (адрес 0 на `mdio_mux-0.0`). Поэтому eth0 существует, но **NO-CARRIER**.

А DTB «2101» (у которого внешний PHY прописан правильно в теории) **не грузится на этой плате вообще** — виснет на логотипе «X96» (несовместима остальная конфигурация платы: статусы узлов, UART, GPU и т.д.).

**Решение — гибрид:** взять работающую базу от **Q1** и вшить в неё внешний PHY-узел из **2101** (RGMII, JL2101, reset-gpio). Приставка грузится (всё остальное от Q1 работает), а Ethernet прыгает на внешний гигабитный чип.

---

## 2. Файлы в этой папке

| Файл | Назначение |
|---|---|
| `meson-sm1-x96-max-plus-q1-rgmii.dtb` | **ГОТОВЫЙ рабочий DTB** — именно он даёт Ethernet 1Гбит |
| `uEnv.txt` | Рабочий uEnv с `FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb` (копия с приставки; **UUID корневого раздела заменён на плейсхолдер — подставьте свой**: `blkid` покажет UUID вашего раздела) |
| `meson-sm1-x96-max-plus-q1.dtb` | Оригинальный Q1 (для отката / пересборки) |
| `meson-sm1-x96-max-plus-2101.dtb` | Оригинальный 2101 (источник внешнего PHY) |
| `meson-sm1-x96-max-plus-ip1001m.dtb`, `-2.dtb` | Для справки (другие ревизии платы) |
| `uEnv.txt.bak-q1rom` | Бэкап uEnv до эксперимента с q1-rgmii |
| `build_q1_rgmii.sh` | Скрипт автоматической сборки гибридного DTB |
| `fix_eth_manual.sh` | Скрипт быстрой ручной настройки eth0 (поднять + DHCP) |

---

## 3. Быстрое применение (если DTB уже готов)

1. Скопировать `meson-sm1-x96-max-plus-q1-rgmii.dtb` в `/boot/dtb/amlogic/` (или `/boot/dtb/` — зависит от сборки; в ophub-сборках путь `/boot/dtb/amlogic/`).

2. Отредактировать `/boot/uEnv.txt` — строка:

   ```
   FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb
   ```

   > НЕ трогать остальные строки (LINUX/INITRD/APPEND). Без кавычек, без пробелов.

3. Перезагрузиться.

4. Проверить:

   ```bash
   dmesg | grep -iE 'eth0: PHY|Link is Up'
   cat /sys/class/net/eth0/carrier   # должно быть 1
   ethtool eth0 | grep Speed          # должно быть 1000Mb/s
   ip -br addr show eth0
   ```

5. Если IP не пришёл сам — закрепить NM-профиль (один раз):

   ```bash
   nmcli con add type ethernet ifname eth0 con-name eth0 ipv4.method auto
   nmcli con up eth0
   ```

---

## 4. Как собрать гибридный DTB заново (руками)

На приставке (или на Linux-ПК):

```bash
apt install -y device-tree-compiler

dtc -q -I dtb -O dts -o /tmp/q1.dts /boot/dtb/amlogic/meson-sm1-x96-max-plus-q1.dtb
```

В `/tmp/q1.dts` два изменения:

**(a) Узел `ethernet@ff3f0000`** — добавить RGMII-параметры:

```
pinctrl-names = "default";
pinctrl-0 = <0xbf 0xc0>;            # eth_pins + eth_rgmii_pins (уже есть в Q1!)
phy-handle = <0x200>;               # новый phandle внешнего PHY
phy-mode = "rgmii";
amlogic,tx-delay-ns = <0x02>;
snps,aal;
snps,rxpbl = <0x08>;
snps,txpbl = <0x08>;
```

> phandle `0xbf` (eth) и `0xc0` (eth-rgmii) брать из своего `/tmp/q1.dts` — они стабильны для сборки Q1, но лучше проверить (`grep -A2 'phandle'` рядом с узлом `eth {`). `0x200` — новый, свободный.

**(b) В пустой узел `mdio@0`** (внутри `mdio-multiplexer@4c000`) добавить PHY:

```
ethernet-phy@0 {
    reg = <0x00>;
    max-speed = <0x3e8>;
    reset-assert-us = <0x7530>;
    reset-deassert-us = <0x13880>;
    reset-gpios = <0x2b 0x0f 0x07>;       # bank@40 пин 15 (взять phandle bank@40 из q1.dts)
    interrupt-parent = <0x11b>;           # interrupt-controller@f080 (взять из q1.dts)
    interrupts = <0x1a 0x08>;
    phandle = <0x200>;
};
```

Компиляция и установка:

```bash
dtc -q -I dts -O dtb -o /boot/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb /tmp/q1.dts
# затем правка uEnv.txt как в п.3
```

---

## 5. Откат (если что-то пошло не так)

Чтобы вернуть состояние «как было»:

```bash
sed -i 's|FDT=.*|FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1.dtb|' /boot/uEnv.txt
sync
reboot
```

Или восстановить бэкап:

```bash
cp /boot/uEnv.txt.bak-q1rom /boot/uEnv.txt
reboot
```

> Если приставка не грузится вовсе (висит логотип): вынуть флешку, вставить в ПК, на разделе BOOT отредактировать `uEnv.txt` (та же строка FDT), вставить обратно.

---

## 6. Диагностика для других плат X96 Max Plus

```bash
cat /proc/device-tree/model
ls /sys/bus/mdio_bus/devices/           # какие PHY видит ядро
for d in /sys/bus/mdio_bus/devices/*; do echo "$d -> $(cat $d/phy_id 2>/dev/null)"; done
ethtool eth0 | grep -E 'Speed|Link detected'
```

По `phy_id` выбирать DTB:
- `0x937c4032` → JL2101 → гибридный `q1-rgmii` (этот рецепт)
- `0x01803301` и нет других → внутренний 100M PHY (рабочий штатный порт не даст, повторить гибрид)
- IP1001M → `-ip1001m.dtb` или `-ip1001m-2.dtb` + `ethtool -s eth0 speed 100`

---

## 6.5 АВТОПОДЪЁМ eth0 после перезагрузки (ВАЖНО)

Даже с рабочим DTB после холодной перезагрузки eth0 может не подняться: JL2101 «просыпается» дольше, чем опрос начинается, → PHY не привязывается (в dmesg есть DWMAC1000, но НЕТ строки `PHY [...] JL2xxx`). Лечится перепривязкой `ip link set eth0 down && up`.

Юнит автоподъёма (файл `eth0-phy-retry.service` в этой папке):

```bash
sudo cp eth0-phy-retry.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now eth0-phy-retry.service
```

Что делает: ждёт сеть → поднимает eth0 → если carrier нет → down/up (перепривязка PHY) → если IP нет → dhclient. Проверено: после ребута штатный LAN сам встаёт на 1Gbps и берёт DHCP.

## 6.6 Про Proxmox (не повторять ошибку)

PVE-порт на Armbian-ядре 6.18.56 (arm64, TV-бокс) НЕстабилен: `pvedaemon`/`pveproxy` стабильно падают SEGV даже при живом pmxcfs. Это ограничение порта, не пользователя. Для умного дома надёжнее Docker + Portainer + HA-контейнер. Если PVE уже стоит и мешает — удалить:

```bash
armbian-config --api module_proxmox purge   # или apt-remove вручную
```

## 7. Примечания

- Wi-Fi W522A и Bluetooth на 2101W в mainline ядре **не работают** — нужен USB-dongle. Для серверной задачи не критично.
- Рабочий канал `eth1` (USB-Ethernet) остаётся параллельным резервом, не мешает.
- После `apt upgrade` / пересборки ядра `/boot/dtb/amlogic/` может перезаписаться — держите `q1-rgmii.dtb` и `uEnv.txt` в этой папке как резерв и повторите копирование при необходимости.