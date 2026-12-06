# X96 Max Plus 2101W — native Gigabit Ethernet (JL2101) fix for Armbian

A ready-to-use fix for the **X96 Max Plus (revision 2101W)** TV box, where the native Ethernet port gives `NO-CARRIER` with every stock DTB.

> Tested live (October 2026): Armbian 26.11.0 **trixie** (Debian 13), kernel **6.18.56-ophub**, board X96 Max Plus **2101W**, LAN chip **JL2101** (JLSemi, gigabit).
> Result: **native 1 Gbit/s Ethernet works**, DHCP gets an address, the network survives reboots.

## The problem

The "2101" label covers different board revisions with different PHYs:

| PHY (`phy_id`) | Chip | LAN |
|---|---|---|
| `0x937c4032` | JL2101 (JLSemi) | ✅ target, gigabit |
| `0x01803301` | internal 100M PHY, Amlogic G12A | not wired to RJ45 |
| `0x02430d90` | IP1001M (IC Plus) | 100M only |

The "Q1" DTB boots, but only activates the **internal** 100M PHY — while the RJ45 is wired to the **external** JL2101 → `NO-CARRIER`.
The "2101" DTB (which has the correct external PHY) does not boot on this revision at all (hangs on the logo).

**Solution — a hybrid DTB**: bootable Q1 base + the external PHY node (RGMII, JL2101, reset-gpio) merged in from 2101.

## What's inside

- `SKILL.md` — full documentation: diagnosis, how to apply, manual DTB rebuild, rollback, diagnostics for other revisions
- `meson-sm1-x96-max-plus-q1-rgmii.dtb` — **ready working DTB**
- `eth0-phy-retry.service` — systemd unit that auto-raises eth0 after a reboot (the JL2101 wakes up slower than the kernel's PHY probing)
- `build_q1_rgmii.sh` — hybrid DTB build script
- `fix_eth_manual.sh` — quick manual network setup
- `uEnv.txt` — working uEnv (root partition UUID replaced with a placeholder — substitute yours: `blkid`)
- original `q1.dtb`, `2101.dtb`, `ip1001m.dtb` — for rollback and rebuilding

## Quick start

1. Copy `meson-sm1-x96-max-plus-q1-rgmii.dtb` to `/boot/dtb/amlogic/`
2. In `/boot/uEnv.txt` set: `FDT=/dtb/amlogic/meson-sm1-x96-max-plus-q1-rgmii.dtb`
3. Reboot
4. Details and rollback — see [SKILL.md](SKILL.md)

## Identify your revision

```bash
for d in /sys/bus/mdio_bus/devices/*; do echo "$d -> $(cat $d/phy_id 2>/dev/null)"; done
```
