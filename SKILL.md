# X96 Max Plus 2101W — Armbian, fixing the native Ethernet (1 Gbit)

> Tested live (October 2026): Armbian 26.11.0 **trixie** (Debian 13), kernel **6.18.56-ophub**, board X96 Max Plus **2101W**, LAN chip **JL2101** (JLSemi, gigabit).
> Result: **native 1 Gbit/s Ethernet works**, DHCP gets an address, the network survives reboots.

---

## 1. Diagnosis: why "no DTB works"

The 2101W problem is **revision confusion**. Different boards ship under this label:

| PHY (by `phy_id`) | What it is | LAN |
|---|---|---|
| `0x937c4032` | **JL2101** (JLSemi) — external PHY, gigabit | ❗ target |
| `0x01803301` | Internal 100M SoC PHY (Amlogic G12A) | not wired to RJ45 |
| `0x02430d90` | IP1001M (IC Plus) | "1G" — actually only 100M |

**The main catch:** the "Q1" DTB boots, but it only enables the **internal** 100M PHY (address 8 on `mdio_mux-0.1`) — while the RJ45 is physically wired to the **external** JL2101 (address 0 on `mdio_mux-0.0`). So eth0 exists but shows **NO-CARRIER**.

And the "2101" DTB (which describes the external PHY correctly in theory) **does not boot on this board at all** — it hangs on the "X96" logo (the rest of the board config is incompatible: node statuses, UART, GPU, etc.).

**The solution is a hybrid:** take the working **Q1** base and merge the external PHY node from **2101** (RGMII, JL2101, reset-gpio) into it. The box boots (everything else comes from Q1 and works), and Ethernet switches to the external gigabit chip.

---

## 2. Files in this folder

| File | Purpose |
|---|---|
| `meson-sm1-x96-max-plus-q1-rgmii.dtb` | **Ready working DTB** — this is the one that brings up 1 Gbit Ethernet |
| `uEnv.txt` | Working uEnv with `FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb` (copied from the box; **the root partition UUID is replaced with a placeholder — substitute yours**: `blkid` shows your partition's UUID) |
| `meson-sm1-x96-max-plus-q1.dtb` | Original Q1 (for rollback / rebuilding) |
| `meson-sm1-x96-max-plus-2101.dtb` | Original 2101 (source of the external PHY node) |
| `meson-sm1-x96-max-plus-ip1001m.dtb`, `-2.dtb` | For reference (other board revisions) |
| `build_q1_rgmii.sh` | Automated build script for the hybrid DTB |
| `fix_eth_manual.sh` | Quick manual eth0 setup script (raise + DHCP) |

---

## 3. Quick application (if the DTB is already built)

1. Copy `meson-sm1-x96-max-plus-q1-rgmii.dtb` to `/boot/dtb/amlogic/` (or `/boot/dtb/` — depends on the build; in ophub builds the path is `/boot/dtb/amlogic/`).

2. Edit `/boot/uEnv.txt` — the line:

   ```
   FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb
   ```

   > Do NOT touch the other lines (LINUX/INITRD/APPEND). No quotes, no spaces.

3. Reboot.

4. Verify:

   ```bash
   dmesg | grep -iE 'eth0: PHY|Link is Up'
   cat /sys/class/net/eth0/carrier   # must be 1
   ethtool eth0 | grep Speed         # must be 1000Mb/s
   ip -br addr show eth0
   ```

5. If the IP didn't arrive on its own — pin the NM profile (once):

   ```bash
   nmcli con add type ethernet ifname eth0 con-name eth0 ipv4.method auto
   nmcli con up eth0
   ```

---

## 4. How to rebuild the hybrid DTB manually

On the box (or on a Linux PC):

```bash
apt install -y device-tree-compiler

dtc -q -I dtb -O dts -o /tmp/q1.dts /boot/dtb/amlogic/meson-sm1-x96-max-plus-q1.dtb
```

Two changes in `/tmp/q1.dts`:

**(a) The `ethernet@ff3f0000` node** — add the RGMII parameters:

```
pinctrl-names = "default";
pinctrl-0 = <0xbf 0xc0>;            # eth_pins + eth_rgmii_pins (already present in Q1!)
phy-handle = <0x200>;               # new phandle of the external PHY
phy-mode = "rgmii";
amlogic,tx-delay-ns = <0x02>;
snps,aal;
snps,rxpbl = <0x08>;
snps,txpbl = <0x08>;
```

> Take phandles `0xbf` (eth) and `0xc0` (eth-rgmii) from your own `/tmp/q1.dts` — they are stable for the Q1 build, but verify them (`grep -A2 'phandle'` near the `eth {` node). `0x200` is new and free.

**(b) The empty `mdio@0` node** (inside `mdio-multiplexer@4c000`) — add the PHY:

```
ethernet-phy@0 {
    reg = <0x00>;
    max-speed = <0x3e8>;
    reset-assert-us = <0x7530>;
    reset-deassert-us = <0x13880>;
    reset-gpios = <0x2b 0x0f 0x07>;       # bank@40 pin 15 (take the bank@40 phandle from q1.dts)
    interrupt-parent = <0x11b>;           # interrupt-controller@f080 (take from q1.dts)
    interrupts = <0x1a 0x08>;
    phandle = <0x200>;
};
```

Compile and install:

```bash
dtc -q -I dts -O dtb -o /boot/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb /tmp/q1.dts
# then edit uEnv.txt as in step 3
```

---

## 5. Rollback (if something went wrong)

To return to the previous state:

```bash
sed -i 's|FDT=.*|FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1.dtb|' /boot/uEnv.txt
sync
reboot
```

Or restore the backup:

```bash
cp /boot/uEnv.txt.bak-q1rom /boot/uEnv.txt
reboot
```

> If the box does not boot at all (the logo hangs): pull the flash drive, insert it into a PC, edit `uEnv.txt` on the BOOT partition (the same FDT line), insert it back.

---

## 6. Diagnostics for other X96 Max Plus boards

```bash
cat /proc/device-tree/model
ls /sys/bus/mdio_bus/devices/           # which PHYs the kernel sees
for d in /sys/bus/mdio_bus/devices/*; do echo "$d -> $(cat $d/phy_id 2>/dev/null)"; done
ethtool eth0 | grep -E 'Speed|Link detected'
```

Pick the DTB by `phy_id`:
- `0x937c4032` → JL2101 → hybrid `q1-rgmii` (this recipe)
- `0x01803301` and nothing else → internal 100M PHY (the native port won't work; repeat the hybrid)
- IP1001M → `-ip1001m.dtb` or `-ip1001m-2.dtb` + `ethtool -s eth0 speed 100`

---

## 6.5 Auto-raising eth0 after a reboot (IMPORTANT)

Even with a working DTB, after a cold reboot eth0 may not come up: the JL2101 "wakes up" slower than the probing starts → the PHY never attaches (dmesg shows DWMAC1000, but there is NO `PHY [...] JL2xxx` line). The fix is re-binding: `ip link set eth0 down && up`.

Auto-raise unit (the `eth0-phy-retry.service` file in this folder):

```bash
sudo cp eth0-phy-retry.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now eth0-phy-retry.service
```

What it does: waits for the network → raises eth0 → if there is no carrier → down/up (PHY re-bind) → if there is no IP → dhclient. Tested: after a reboot the native LAN comes up at 1 Gbps on its own and gets DHCP.

## 6.6 About Proxmox (don't repeat the mistake)

The PVE port on the Armbian kernel 6.18.56 (arm64, TV box) is NOT stable: `pvedaemon`/`pveproxy` reliably crash with SEGV even with a live pmxcfs. This is a port limitation, not a user error. For a smart home, Docker + Portainer + an HA container is more reliable. If PVE is already installed and in the way — remove it:

```bash
armbian-config --api module_proxmox purge   # or apt-remove manually
```

## 7. Notes

- Wi-Fi W522A and Bluetooth on the 2101W do **not** work in the mainline kernel — a USB dongle is needed. Not critical for a server task.
- The working `eth1` channel (USB-Ethernet) remains a parallel backup and does not interfere.
- After `apt upgrade` / a kernel rebuild, `/boot/dtb/amlogic/` may get overwritten — keep `q1-rgmii.dtb` and `uEnv.txt` in this folder as a backup and repeat the copy if needed.
