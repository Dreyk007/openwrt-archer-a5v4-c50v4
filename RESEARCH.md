# Research and Measurements

The measurements, source checks and decisions behind this build. Until 2026-11-02 nothing had run on a router: the sizes come from test builds, everything else from the sources; [section 12](#12-tests-on-the-router) has the tests on the router since. Each section ends with its decision; decisions taken after the research carry their date.

**Contents:** [Method and sources](#method-and-sources) · [1. Hardware](#1-hardware-flash-layout-and-installation) · [2. Programs](#2-size-of-the-programs) · [3. Kernel](#3-size-of-the-kernel) · [4. IPv6](#4-ipv6) · [5. Compiler](#5-compiler-and-flags) · [6. mt76 fixes](#6-wi-fi-driver-fixes-from-mt76-master) · [7. WISP](#7-wi-fi-client-and-access-point-wisp) · [8. Routing, acceleration, IPTV](#8-routing-acceleration-and-iptv) · [9. Hardening](#9-kernel-hardening) · [10. What the image leaves out](#10-what-the-image-leaves-out) · [11. zram](#11-zram) · [12. Router tests](#12-tests-on-the-router) · [13. VPN](#13-vpn-wireguard-and-amneziawg) · [14. DoH](#14-encrypted-dns-doh) · [15. The 4pda thread](#15-the-4pda-thread) · [16. The OpenWrt forum](#16-the-openwrt-forum) · [17. Firmware updates](#17-firmware-updates-from-luci) · [18. WAN link watch](#18-wan-link-watch) · [19. ACS](#19-automatic-channel-selection) · [20. AX3200 fixes](#20-the-fixes-of-openwrt-ax3200-2026-11-19-to-2026-11-23-2026-11-29) · [21. NTP over DHCP](#21-the-ntp-server-announced-over-dhcp-2026-12-09) · [Sources](#sources)

## Method and sources

**Preliminary research** (2026-10-31, kept outside the repository): test builds of OpenWrt 25.12.6 for this router on the build PC (24 threads), without a router. The sizes of sections 2, 3 and 5 come from it.

* **Programs:** the official ImageBuilder of 25.12.6 (`ramips/mt76x8`), exact size of `root.squashfs`. The ImageBuilder reproduces the official package set byte for byte, so the differences are the packages alone.
* **Kernel:** Linux 6.12.112 with the patches of OpenWrt 25.12.6 (generic and ramips), the toolchain of the official SDK, the kernel configuration of the SDK as the base. Flash = `vmlinux` compressed with LZMA as OpenWrt does it; RAM = text + data + bss. The base build matched the released `kernel.bin` (2074.6 against 2074.2 KiB).
* **Full builds:** the whole tree; image size `sysupgrade.bin` rounded to the 64 KiB erase block.

**An independent review of it** (2026-10-31, also outside the repository), checked here against the sources:

* Confirmed: `NF_TABLES_INET` depends on `IPV6`, so a kernel without IPv6 leaves fw4 without its tables ([section 4](#4-ipv6)); a hybrid profile of the programs ([section 5](#5-compiler-and-flags)); a watchdog instead of travelmate ([section 7](#7-wi-fi-client-and-access-point-wisp); travelmate was chosen instead); LAN traffic leaking through the WAN port during boot (also on the OpenWrt wiki).
* Wrong: the mt76 commits `16f56d6` and `a89e409` do not exist, `82c085f` ("wake queues after reconfig") is already part of the 25.12 pin, and several commit descriptions are swapped ([section 6](#6-wi-fi-driver-fixes-from-mt76-master)); `factory-uboot` has 192 KiB, not 128; software flow offloading does work together with SQM (on the AX3200).

**Source checks** (2026-10-31 and 2026-11-01): tag `v25.12.6`, the Linux stable tree at `v6.12.112`, `openwrt/mt76` master at `0936617`, the feeds pinned in `feeds.conf.default` (packages `093d551675`, luci `75a306df84`), the release files of 25.12.6 (`profiles.json`, the manifest of `ramips/mt76x8`), the OpenWrt wiki of the Archer C50 and DeviWiki.

**Build environment and reference build** (2026-11-01 and 2026-12-23). The container of `docker/Dockerfile` (Debian testing, host GCC 16.2.0) builds OpenWrt without changes. `reference.config` is the official build configuration (`config.buildinfo` of ramips/mt76x8) reduced to this router; it keeps `ALL_KMODS`, the kernel debug information, `PKG_ASLR_PIE_REGULAR` and the LuCI set of the release, and is the same for 25.12.6 and 25.12.7. Built from the plain 25.12.6 source it matches the official image. Built in this tree on 25.12.7, with the patches of this build, `-O2` and no MIPS16, the same 143 packages give an image 320 KiB larger, since the programs are built for speed ([section 5](#5-compiler-and-flags)). That build needs `a5v4-kernel.config` moved aside: the fragment turns USB off, and `ALL_KMODS` then stops at `kmod-sound-midi2` (no `snd-ump.ko`).

| | Plain 25.12.6 | Official 25.12.7 | This tree, 25.12.7 |
|---|---|---|---|
| `sysupgrade.bin` | 5953 KiB (1663 KiB free of 7616) | 5952.3 KiB | 6273 KiB (1343 KiB free) |
| Kernel in flash | 2075 KiB | 2085 KiB | 2086 KiB |
| `root.squashfs` | 3828 KiB | 3839 KiB | 4140 KiB |
| Kernel in RAM (`vmlinux.elf`, text + data + bss) | 7056 KiB | | 7091 KiB |
| Loadable modules in the image | 57 | | 57 |

The official 25.12.6 image also has 5952.3 KiB: the images are padded to 64 KiB blocks.

The build took 18 min on the build PC (24 threads, empty compiler cache); the same seed for QEMU afterwards 7 min, since both targets share the `mipsel_24kc` packages of one tree. OpenWrt rebuilds a package when its own options change, not when the toolchain or the global compiler flags do, and all GCC versions share one target staging directory: the first GCC 15 build in the tree of the reference (GCC 14) linked procd against the host's `libubox` (`file in wrong format`). `build.sh` therefore cleans the target build when these change. The kernel to measure is `build_dir/…/linux-ramips_mt76x8/vmlinux.elf`: `linux-*/vmlinux` is the last kernel built, the one of the initramfs image, with 3.8 MB of root file system in its `.init.data`.

**QEMU bench** (`tests/qemu/bench.sh`, 2026-11-01). malta/le runs the same `mipsel_24kc` programs as the router, with `-cpu 24KEc -m 64`, the root file system on a virtual disk, a LAN client and a WAN side in network namespaces. It checks DHCP, DNS (names of the router and of DHCP clients, forwarding), the NTP server, LuCI (page, login, an rpc call, the Russian translation), the WAN address, fw4, NAT, closed SSH and LuCI on the WAN, `reject` (TCP reset and ICMP port unreachable), the absence of IPv6 settings without IPv6 in the kernel, flow offloading over DHCP and PPPoE, WireGuard (handshake, SSH to the router through the tunnel), IPTV (a multicast stream from the WAN to a LAN client through `igmpproxy`, none without it, the same stream over HTTP from `udpxy`), WPA2 between two `mac80211_hwsim` radios, the Wi-Fi drivers of the router (they load without hardware), the kernel log and settings across a reboot. The official malta image and the QEMU build of `reference.config` pass all checks, except those the image has nothing for (WireGuard; the NTP server, which is off in the official configuration). A test build with WireGuard added passed the WireGuard checks, and the NTP check passed with the server switched on. Its numbers are not the router's: TCG emulation has no relation to the speed of a 24KEc, and the malta kernel needs more RAM (11.7 MB for the same seed); `MemAvailable` (about 16 MB of 52 MB) only compares builds with each other.

**The internet behind the ISP** (`--internet`, 2026-12-10). The bench can connect its WAN side to the real internet: a veth pair in `198.51.100.0/30` (TEST-NET-2) routes the wan namespace through the container, which masquerades what arrives from it and drops every forwarded destination in the private and special-use ranges (`10/8`, `172.16/12`, `192.168/16`, `100.64/10`, `169.254/16`, `127/8`, `0/8`, `224/4`, `240/4`, and the container's own address and gateway) in an `nft` table of its own with counters, and forwards no IPv6. The ISP's dnsmasq then forwards to public resolvers (`1.1.1.1`, `8.8.8.8`) instead of answering only its own names. With the mode the bench checks that the router and a LAN client reach the internet over HTTPS, that the private destinations stay unreachable while the container itself reaches its gateway, that DoH resolves real names with no clear-text look-up on the WAN (`tcpdump`), that NTP sets the clock after a 1 h setback and after an emulated boot with a 28-day-old clock (the services restarted with the clock set; the case skips itself where that date is outside every DoH certificate), and that the update check names the latest real GitHub release. Without the flag nothing changes, and a capture of the container's uplink during a default run shows that it sends no packet to the internet. The mode's cost: some of the build PC's traffic goes to the public internet (a few lookups, one NTP sync per clock case, one update check per run, no downloads).

Pitfalls of the bench, so they are not met again:
* On malta the first `-nic` is the onboard card (PCI slot `0x0b`) and becomes `eth0`.
* OpenWrt's dnsmasq never forwards the special-use domains of RFC 6761 (`.test`, `.local`, …; `/usr/share/dnsmasq/rfc6761.conf`), and its rebind protection drops answers in the documentation ranges of RFC 5737, which dnsmasq treats as private; the internet host of the bench is 198.18.0.1 under an ordinary domain.
* hostapd refuses the world domain `00` that `mac80211_hwsim` radios start with (`Cannot enable IEEE 802.11d without setting the country_code`); in 25.12 the default Wi-Fi interfaces also carry `disabled '1'` of their own.
* The bench runs as root; a root-owned `tmp/` makes the next build fail its `working-gcc` check, so the bench returns `tmp/` to the owner of the checkout.
* A bare `wait` in the bench waits for its long-running helpers too (dnsmasq, `pppoe-server`); wait for a PID.
* `MemAvailable` on 64 MB is a rough measure: OpenWrt sets `vm.min_free_kbytes` to 8192 on 64 MB (`/etc/init.d/sysctl`), and the estimate subtracts the reserve and up to the low watermark (10 MB) of the page cache, so it moves with what happens to be cached when it is read. Right after SSH came up it showed 19016 KiB for the IPv6 step and 14240 KiB for the packages step; read 90 s after boot the two were 15464 and 15344 KiB, with the same processes and slab. The bench reads it 90 s after boot since 2026-11-02.
* A boot without network is examined on the serial console: QEMU with `-serial stdio` and commands piped in after the boot. The bench's serial console is a socket since 2026-12-09 (`tmp/qemu-bench/console.sock`, logged to `console.log`), so a `--hook` reaches it with `con` without SSH; the QEMU monitor is `monitor.sock`.
* **Two network cards on one IRQ stall under load** (2026-12-09). QEMU's malta routes the interrupts of PCI slots `0x0b` (the onboard card), `0x12` and `0x13` to IRQ 11 of the emulated 8259, `0x14` to IRQ 10, and gives `0x11` none. With the WAN card in `0x12`, as before, both cards shared IRQ 11, and under the iperf3 of the flow offloading checks (100–340 Mbit/s in TCG, through NAT with flow offloading) the interrupt stopped arriving for good: its counter in `/proc/interrupts` stayed put, `eth1` reported transmit timeouts, and neither card passed traffic again, not after `ip link set down` and `up` either. The guest ran on: the program counter from the QEMU monitor sat in the idle loop (`mips_ihb`), the load was 0.02, memory was free, the serial console answered. Every full run stalled at one of its loads: six runs on 2026-12-08 and 09, with our image and with the official malta image of 25.12.6, with 64 and 128 MiB; the same in a plain `docker run` with the options of `docker/run.sh`, on host kernels 7.3.5 and 7.3.6, with QEMU 11.1.3+ds-1 and +ds-2 and with `e1000` instead of `pcnet` (checked by the session of openwrt-ax3200). iperf3 at 50 Mbit/s made it rarer, not gone (one full run of three stalled). Eight loads in a row at the full rate stalled at the first to third with the cards on one IRQ (slots `0x12` and `0x13`, four runs) and passed all with the WAN card in `0x14` on IRQ 10; three full runs with it passed (101 PASS each, iperf3 at 270–310 Mbit/s), without a single transmit timeout. The bench therefore puts the WAN card there, bounds iperf3 with `timeout` (it waits for minutes on a stalled connection) and writes `silent-<check>.txt` (program counter, serial console) when the router stops answering after the load. Why the run of 2026-11-29 passed is not known: its logs are gone.

**Pitfalls for the tests on the router**, from the AX3200 build:

* The Wi-Fi link rate changes after every reconnect, so firmwares or settings are compared only in interleaved runs on one connection.
* Power save of the Wi-Fi client adds latency spikes of tens of ms: switch it off for latency tests (`iw dev <wlan> set power_save off`), except in the power save tests.
* CPU per Mbit/s is only comparable at similar throughput.
* The Ethernet ports are 100 Mbit/s: wired tests only show the CPU load at line rate. The CPU limits Wi-Fi ↔ Wi-Fi, the Wi-Fi client (WISP) ↔ LAN and WireGuard.
* Do not ping the ISP gateway at a high rate: gateways rate-limit ICMP. Ping external hosts (1.1.1.1, 8.8.8.8).

## 1. Hardware, flash layout and installation

| Part | What it is | Notes |
|---|---|---|
| SoC | MediaTek MT7628AN, MIPS 24KEc, 575 MHz, one core | 64 KiB I-cache, 32 KiB D-cache, no FPU; OpenWrt builds for `CPU_TYPE:=24kc` (`mipsel_24kc`) |
| Flash | 8 MiB SPI NOR, 64 KiB erase blocks | GigaDevice GD25Q64 on the unit of the tests; Winbond W25Q64 and cFeon EN25QH64A on other units ([section 15](#15-the-4pda-thread)) |
| RAM | 64 MiB DDR2 (ESMT M14D5121632A) | |
| 2.4 GHz | in the MT7628, 2×2 802.11n | `mt7603e` (`kmod-mt7603`, a default package of the subtarget) |
| 5 GHz | MT7612E on PCIe, 2×2 802.11ac | `mt76x2e` (`kmod-mt76x2`, the device package) |
| Ethernet | switch in the SoC, 4 × LAN + 1 × WAN, 100 Mbit/s | `rt5350-eth` frame engine, `rt3050-esw`, `swconfig` |
| Other | four fixed antennas; FCC ID TE7C50V3; 9 V / 0.85 A | |

Partitions (`target/linux/ramips/dts/mt7628an_tplink_8m-split-uboot.dtsi`):

| Partition | Offset | Size | Contents |
|---|---|---|---|
| `factory-uboot` | `0x000000` | 192 KiB | first bootloader: TFTP and web recovery; read-only |
| `boot` | `0x030000` | 128 KiB | second bootloader, which starts the kernel; read-only |
| `firmware` | `0x050000` | 7616 KiB | OpenWrt: kernel, squashfs, settings (jffs2) |
| `config` | `0x7c0000` | 64 KiB | settings of the stock firmware; read-only |
| `rom` | `0x7d0000` | 64 KiB | base MAC address at `0xf100`; read-only |
| `romfile` | `0x7e0000` | 64 KiB | flag of the stock firmware's upgrade (below) |
| `radio` | `0x7f0000` | 64 KiB | Wi-Fi calibration: MT7628 at `0x0`, MT7612E at `0x8000`; read-only |

* The C50 v3 is the same hardware without the split bootloader and has 7808 KiB for the firmware; the C50 v4 has 7616 KiB (`IMAGE_SIZE` in `target/linux/ramips/image/mt76x8.mk`).
* **Archer A5 v4 / v4.20:** not described in OpenWrt. Users of the [4pda thread](https://4pda.to/forum/index.php?showtopic=964235) have installed the official C50 v4 images from 19.07 to 25.12.5 on it, and the unit of the tests has run OpenWrt before. The Archer A5 v6 / C50 v6 is other hardware (MT7613BEN for 5 GHz, driver `mt7663`) and takes only the images of the C50 v6 ([section 15](#15-the-4pda-thread)).
* **Official 25.12.6:** only `sysupgrade.bin` (5952.3 KiB) and `initramfs-kernel.bin`; the default packages include `apk-mbedtls`, `ca-bundle`, `uclient-fetch`, `libustream-mbedtls`, `odhcp6c`, `odhcpd-ipv6only`, `wpad-basic-mbedtls` (`profiles.json` of the release). OpenWrt lists devices with 8 MiB of flash and 64 MiB of RAM as not recommended for new purchases, but builds 25.12 for them.
* **No `factory.bin`:** the commit that added the device ([`01dcd574a248`](https://github.com/openwrt/openwrt/commit/01dcd574a24864c10a9c4df4304a3ce0da5c11a9), David Bauer, 2018) explains that every installation method needs the second U-Boot inside the image, which OpenWrt does not ship. **A `sysupgrade.bin` uploaded in the stock web interface bricks the router** (a reboot loop with blinking LEDs; OpenWrt wiki).
* **TFTP recovery:** the first bootloader loads `tp_recovery.bin` from `192.168.0.66` (the computer, on a LAN port) when the reset button is held at power-on until the WPS LED lights (about 8–10 s); after each attempt wait at least 3 minutes or until three or more LEDs light, or the router may brick (wiki). A `tp_recovery.bin` with OpenWrt is either the tested file "OpenWRT - Archer A5 v4 (C-50).zip" of the 4pda thread ([post #95](https://4pda.to/forum/index.php?showtopic=964235&view=findpost&p=94344439), 2020: a 19.07 snapshot with LuCI on `192.168.1.1`, and the stock recovery file next to it) or made from a TP-Link firmware of the same model (`tpl.bin`) and an OpenWrt `sysupgrade.bin` (`owrt.bin`), as the commit describes:
  ```sh
  dd if=/dev/zero of=tp_recovery.bin bs=196608 count=1
  dd if=tpl.bin of=tmp.bin bs=131584 count=1
  dd if=tmp.bin of=boot.bin bs=512 skip=1
  cat boot.bin >> tp_recovery.bin
  cat owrt.bin >> tp_recovery.bin
  ```
  Checked on 2026-11-18: the commit and the wiki ("v4 and v5 instructions"; openwrt.org now makes browsers solve a proof of work, so the copy of 2026-08-14 in the Wayback Machine) give these five commands character for character. The file mirrors the flash from offset 0: 192 KiB in place of the first bootloader, then `boot` and `firmware`. On the unit of the tests (dump of 2026-11-03) the first bootloader (U-Boot 1.1.3 of 2018-12-13) loads the file to `0x80060000` and writes it with computed offsets (`erase tplink %x %x;cp.b %x %x %x`); the second (2019-01-25) carries the same command with the fixed offsets of the C50 v3 layout (`0x20000`, length `0x7a0000`). `boot.bin` (the first 131584 bytes of `tpl.bin` followed by `owrt.bin`) can also be uploaded in the stock web interface; the wiki links community 19.07 images made this way. After any of these, install the target image with `sysupgrade -n`: on 4pda, upgrades from 19.07 with kept settings left the router without Wi-Fi.
* **Web recovery:** the stock firmware sets a flag in `romfile` before it writes and clears it afterwards. A router that boots with the flag set starts the web recovery of the bootloader on `192.168.0.1`.
* **Back to stock:** TFTP with the stock recovery file of the 4pda thread ("Восстановление стока Archer A5 v4.rar"); for EU firmware the wiki strips the first 512 bytes: `dd if=orig.bin of=tp_recovery.bin skip=1 bs=512`.
* **Backup:** on OpenWrt, `cat /proc/mtd` lists the partitions; save each of them, e.g. `for m in $(ssh root@192.168.1.1 "grep -o '^mtd[0-9]*' /proc/mtd"); do ssh root@192.168.1.1 "cat /dev/$m" > $m.bin; done`. `radio` and `rom` cannot be replaced: another unit's dump brings a bricked router back, but its Wi-Fi then runs with someone else's calibration. From the stock firmware only a programmer (CH341A with a clip) reads the flash.
* **Risks:** two routers on the OpenWrt forum were bricked by badly prepared `tp_recovery.bin` files (a wrong header, an overwritten calibration partition); one user on 4pda could not go back to older versions after a TFTP flash of 25.12.5, for reasons unknown.
* **UART:** next to the Ethernet ports, 115200 8N1, TP-Link pinout, 3.3 V TTL; holding `4` at boot stops in the U-Boot console.
* **Known issues on the wiki:** poor 2.4 GHz range of some v4 units, fixed in 19.07.7 by an EEPROM chip ID of mt76 (`0x7600`, part of `mt7603_check_eeprom()` ever since); LAN traffic leaks through the WAN port during boot, since the switch has no port isolation until the kernel configures it.
* **The leak, seen on the router** (2026-11-03): after a reboot a Raspberry Pi on the LAN had an address of the ISP's subnet (the router NAKed its renewal as `wrong network`) and had to be replugged. The cause is in `esw_rt3050.c`: at probe (3.2 s after the kernel starts) and at every reset of the switch the driver applies an empty configuration, all ports in one VLAN with all PHYs on, and the VLANs of the board only come from userspace: preinit applies the LAN VLAN at about 23 s, netifd the full configuration at about 70 s. The bootloader of TP-Link writes `disable switch phyport` before it starts the kernel (its boot logs on the wiki), so OpenWrt itself opened the bridge. The driver of OpenWrt main is the same; no fix was found (wiki, forum, patchwork). **Fix (2026-11-03):** the driver keeps the ports that `mediatek,portmap` leaves out of the LAN (`0x3e`: port 0, the WAN port) disabled from a reset until userspace applies a configuration. **Checked on the router** (2026-11-03, `dmesg`): before, `port 0 link up` came at 6.3 s next to the LAN ports; with the fix the LAN port came up at 7.5 s and the WAN port only at 25.2 s, after preinit's switch configuration (which leaves it out of the LAN VLAN), and at netifd's reset it stayed down from 75.7 s until its VLAN was applied at 77.4 s. The Raspberry Pi got its LAN lease, `logread` had no `DHCPNAK`.

**Decision:** profile `tplink_archer-c50-v4`; the build delivers `sysupgrade.bin` only. The README of the first release describes the installation from OpenWrt (`sysupgrade -n`) and from the stock firmware through TFTP recovery, always after a full flash dump. **2026-11-18:** from the stock firmware the README leads with the way the owner checked, the 4pda file with OpenWrt 19.07 and then `sysupgrade -n`. The recipe above follows under a spoiler with its sources, since badly prepared files bricked routers (the risks above).

## 2. Size of the programs

Base set of the preliminary research: `luci-light` with the firewall, PPP and WireGuard pages, PPPoE, `dnsmasq`, `dropbear`, WireGuard, `zram-swap`; without the IPv6 clients (`odhcp6c`, `odhcpd`), `luci-ssl` and attended sysupgrade. The NTP server is part of busybox already (`ntpd` with `FEATURE_NTPD_SERVER`, a busybox default), and busybox builds no `telnetd` in 25.12.

| Variant | `root.squashfs`, KiB | Difference | Wi-Fi client | Wi-Fi security | `mbedtls` |
|---|---|---|---|---|---|
| Base (`wpad-basic-mbedtls`, `apk`, HTTPS) | 3931 | — | yes | WPA2/WPA3, 11r, 11w | yes |
| Base without `apk` and the HTTPS client | 3699 | −232 | yes | WPA2/WPA3, 11r, 11w | yes |
| **`wpad-basic` (internal crypto), no `apk`, no HTTPS** | **3456** | **−475** | **yes** | **WPA2, 11r, 11w** | **no** |
| `wpad-mini`, no `apk`, no HTTPS | 3401 | −530 | yes | WPA2-PSK only | no |
| `hostapd-basic`, no `apk`, no HTTPS | 3316 | −615 | **no** | WPA2, 11r, 11w | no |

* `hostapd-*` has no `wpa_supplicant`, so the router could not be a Wi-Fi client. `wpad-mini` saves 55 KiB more at the cost of 802.11w (PMF) and 802.11r.
* Without the HTTPS client (`libustream-mbedtls`, `ca-bundle`, `uclient-fetch`) the router downloads nothing over HTTPS. `libustream-mbedtls=m` in the seed lets `uhttpd` build without putting the library into the image.
* travelmate pulls in `curl`, `mbedtls` and `ca-bundle`: +692 KiB of squashfs ([section 7](#7-wi-fi-client-and-access-point-wisp)).
* The largest remaining packages (estimated compressed share): libc 277 KiB, mac80211 247, nftables 233, busybox 182, dnsmasq 120, luci-base 118, cfg80211 118, ip-tiny 108, ppp 102, dropbear 86. Trimming busybox further would give 20–40 KiB.
* `ip-tiny` came in only through `wireguard-tools`, which accepts busybox `ip` instead (`DEPENDS:=+!BUSYBOX_CONFIG_IP:ip +!BUSYBOX_CONFIG_FEATURE_IP_LINK:ip`); the official image has no `ip-tiny`.

**Decision:** `wpad-basic`, no `apk`, no HTTPS client of its own, busybox `ip`; the complete list of what the image leaves out is [section 10](#10-what-the-image-leaves-out). WPA3 is not needed; the client mode and PMF stay. **2026-11-02:** WPA3 after all, since `mbedtls` is in the image for libcurl ([section 7](#7-wi-fi-client-and-access-point-wisp)).

**Measured in this tree** (2026-11-01, the packages step; the kernel and IPv6 steps done; KiB). The step removed what [section 10](#10-what-the-image-leaves-out) lists and added LuCI in Russian, WireGuard, travelmate and IPTV:

| | Image | Kernel in flash | `root.squashfs` | Kernel in RAM |
|---|---|---|---|---|
| Before (IPv6 step) | 5377 | 1793 | 3536 | 6018 |
| **The packages step** | **5633** | **1823** | **3753** | **6105** |

Each variant below changes one thing of the packages step; the difference is that of `root.squashfs`:

| Variant | `root.squashfs` | Difference | Notes |
|---|---|---|---|
| without travelmate, `luci-app-travelmate` and its translation, `curl`, `libcurl`, `mbedtls`, `ca-bundle` | 3155 | −598 | the whole cost of WISP with travelmate; less than the 692 KiB of the preliminary research, since libcurl is built without HTTP/2 (`libnghttp2`), zlib, FTP and `file://` (travelmate only uses HTTP(S) with cookies) |
| libcurl without TLS (`LIBCURL_NOSSL`) | 3505 | −248 | no `mbedtls`; HTTPS captive portals fail, `ca-bundle` stays |
| `wpad-basic-mbedtls` (WPA3) instead of `wpad-basic` | 3770 | +17 | `mbedtls` is in the image anyway for libcurl |
| without the Russian translation of LuCI (`LUCI_LANG_ru`) | 3674 | −79 | 4 packages: base, firewall, travelmate, udpxy |
| without `igmpproxy`, `udpxy`, `luci-app-udpxy` and its translation | 3713 | −40 | |
| `ip-tiny` instead of busybox `ip` | 3858 | +105 | |
| with `urngd` | 3759 | +6 | |
| without `rpcd-mod-rrdns` | — | ≈ −4 | the apk is 4 KiB; a dependency of the `luci-light` collection, so it stays (the bar was 8 KiB) |
| PIE off for the network-facing daemons | 3649 | −104 | wpad, dnsmasq, pppd, dropbear, procd, rpcd, ubus and uhttpd without PIE are 16–26 % smaller (wpad 775 → 612 KB, dnsmasq 222 → 180 KB): about 320 KB less code in RAM while they run; their code addresses are then no longer randomised |

WireGuard costs 30 KiB of kernel flash and 87 KiB of kernel RAM (built in) and about 41 KiB of programs (`wireguard-tools` 27, `luci-proto-wireguard` 12, `resolveip` 2 KiB as apk). L2TP for the WAN (added on 2026-11-13: `xl2tpd`, `ppp-mod-pppol2tp`, `kmod-pppol2tp`, `kmod-l2tp`) costs +64 KiB of the image (+61 KiB of `root.squashfs`, Free 1279 → 1215 KiB) and +2 KiB of kernel RAM (against the same build without L2TP, 0 user RAM at idle; [section 13](#13-vpn-wireguard-and-amneziawg)).

* busybox has the `ip` applet in its default configuration, but `BUSYBOX_CONFIG_IP` exists in `.config` only with `CONFIG_BUSYBOX_CUSTOM`; without it `wireguard-tools` (`+!BUSYBOX_CONFIG_IP:ip`) pulled `ip-tiny`. netifd's WireGuard handler calls `ip -br link show`, which busybox does not know; it then adds the link, which is what the check is for. The QEMU bench passes the WireGuard checks with busybox `ip`.
* `zlib` came back with the default options of libcurl and left with them.
* **busybox applets** (2026-11-01): busybox of the packages step built without one applet at a time; the difference of the binary compressed with `xz -9e` (the whole busybox: 451 KB, 207 KiB compressed). Used: whether a script of the image calls it.

| Applet | KiB | Used by the image | What is lost |
|---|---|---|---|
| `hwclock` | 1.0 | `sysfixtime` (only with an RTC); `system` on every start (`hwclock -u --systz`) | nothing: the board has no RTC, and the time zone of the kernel only matters to FAT and the like |
| `mkswap`, `swapon`, `swapoff` | 1.0 | no | nothing: the kernel has no swap |
| `taskset` | 0.7 | no | nothing: one core |
| `brctl` | 2.8 | no | the old bridge tool; netifd and `ip link` do bridges |
| `ifconfig` | 3.1 | no | the old interface tool; busybox `ip` stays |
| `netstat` | 2.5 | no | the list of sockets and connections |
| `nslookup` | 2.6 | no | DNS lookups on the router (the QEMU bench uses it) |
| `traceroute` | 2.1 | no | route tracing |
| `top` | 1.9 | no | the process monitor |
| `time` | 1.6 | no | timing of commands |
| `route` | 1.4 | `/usr/share/udhcpc/default.script` | the old routing tool |
| `nc` | 0.5 | no | netcat |
| `less` | 3.2 | no | the pager |
| `vi` | 11.0 | `sysupgrade -i` | editing files on the router |
| `crond`, `crontab` | 3.1 | `/etc/init.d/cron` | scheduled tasks (LuCI → System → Scheduled Tasks) |
| `du`, `cmp`, `dmesg`, `mknod`, `nice`, `chroot`, `free` | 0.3–0.8 each | | |
| `clear`, `reset`, `resize`, `seq`, `yes`, `fsync`, `uptime`, `mkfifo` | below 0.2 each | | |

  The first four rows (5.5 KiB together) have no function on this router; the tools below them are for diagnostics and use. `/etc/init.d/system` sets the time zone of the kernel with `hwclock -u --systz` without checking for an RTC, so without `hwclock` it would fail with `hwclock: not found` on every start (found when the applets were removed); `packet-steering.uc` calls `taskset` only with two CPUs or more. The preliminary research estimated 20–40 KiB for trimming busybox; all candidates together are about 45 KiB.

**Decision (2026-11-01):** as approved. **2026-11-02:** busybox without `brctl`, `mkswap`, `swapon`, `swapoff` and `taskset` (`root.squashfs` −4 KiB); `hwclock` stays (above). libcurl keeps TLS; libcurl without it is the first candidate if the space runs short. WPA3 is taken ([section 7](#7-wi-fi-client-and-access-point-wisp)): `root.squashfs` 3751 → 3769 KiB with the travelmate patch and the firewall defaults of the same day, the image stays at 5633 KiB. With it, libcurl without TLS saves only 18 KiB (3769 → 3751 KiB), since `mbedtls` stays for wpad. PIE stays on, turning it off is in the space reserve; seccomp stays off (no service of the image sets a policy, [section 10](#10-what-the-image-leaves-out)).

## 3. Size of the kernel

| Variant | Flash, KiB | Kernel RAM, KiB | Cost |
|---|---|---|---|
| Official configuration | 2075 | 7063 | — |
| Without IPv6 | 1967 (−108) | 6696 (−367) | IPv6 (see [section 4](#4-ipv6)) |
| Without small things (debugfs, magic SysRq, seccomp, BPF JIT, multicast routing, multipath, xattr, GPIO sysfs, USB PHY) | 2008 (−66) | 6823 (−240) | nothing the build needs |
| Without IPv6 and small things | 1897 (−178) | 6448 (−615) | |
| + without `ALL_KMODS` (only the image's modules) | 1636 (−439) | 5572 (−1491) | official kmods do not install |
| + `TRIM_UNUSED_KSYMS` | **1452 (−623)** | **4948 (−2115)** | any new module needs a kernel rebuild |
| Without IPv6 and small things, hardening off | 1888 (−187) | 6423 (−640) | kernel protection for 9 KiB |

All at `-Os`. The official kernel is built with `CONFIG_ALL_KMODS=y` and carries built-in options for hundreds of optional modules (XFRM, BPF, SCSI, USB, sound); this is the largest part of the difference. Multicast routing is part of the "small things" here; it stayed for IPTV and went with it on 2026-11-06 ([section 8](#8-routing-acceleration-and-iptv)).

* **Built-in modules:** the 45 modules the image always loads (netfilter/nftables, flow table, PPP/PPPoE, WireGuard, zram, `leds-gpio`) built into the kernel make it 149 KiB larger in flash and 449 KiB in RAM, but the modules themselves go away (216 KiB of flash, 732 KiB of RAM, since every module is rounded up to whole pages): about −67 KiB of flash and −280 KiB of RAM. They do not get faster: OpenWrt allocates MIPS modules next to the kernel and builds them without long calls (`target/linux/generic/hack-6.12/301-01-…`, `301-02-mips-replace-mlong-calls-with-mno-long-calls-if-poss.patch`). 22 modules stay: cfg80211, mac80211, mt76 and their crypto.
* **Options without a switch of their own** go into a kernel configuration fragment: OpenWrt merges `env/kernel-config` last into the target configuration (`LINUX_KCONFIG_LIST` in `include/target.mk`), but its own `CONFIG_KERNEL_*` options and the `KCONFIG` of the selected kmods still override it. `/env` is in `.gitignore`, so the fragment is tracked under another name and copied by `build.sh`.
* `TRIM_UNUSED_KSYMS` needs a whitelist of the symbols that the modules built outside the kernel tree (mac80211, mt76) use: `nm -u` over the image's modules gave 1311 symbols.
* `small_flash` targets already build without swap, `KALLSYMS`, cgroups, namespaces, POSIX message queues, AIO, `FHANDLE`, `FANOTIFY` and ELF core dumps, and with `PROC_STRIPPED` (`config/Config-kernel.in`); their kernel is `-Os` unless set otherwise.
* The budget of the preliminary research put the official kernel at ≈ 6900 KiB of RAM, this table at 7063 KiB (a `vmlinux` built with the official configuration). The router will tell (`dmesg` memory line, `/proc/modules`).

**Measured in this tree** (2026-11-01, the kernel step of the plan; the official package set with GCC 15.3.0, IPv6 still in; each row adds one change to the row above; KiB):

| Change | Image | Kernel in flash | `root.squashfs` | Kernel in RAM | Modules in the image (text + data + bss) |
|---|---|---|---|---|---|
| Start: official set, GCC 15.3.0 | 5889 | 2067 | 3804 | 7022 | 57 |
| `ALL_KMODS` off | 5697 | 1905 | 3771 | 6449 | 57 |
| Kernel `-O2` | 6145 | 2255 | 3864 | 7588 | 57 (1659) |
| The modules the image always loads built in | 6081 | 2401 | 3653 | 8048 | 9 (1169) |
| The approved options off, with seccomp and `procd-seccomp` | 5761 | 2134 | 3609 | 7169 | 9 (1085) |
| `TRIM_UNUSED_KSYMS` | **5569** | **1927** | **3608** | **6460** | **9 (1085)** |

* The image is rounded up to 64 KiB erase blocks; kernel plus `root.squashfs` is the finer measure.
* **`-O2`** costs 350 KiB of kernel in flash and 1139 KiB of kernel RAM here, more than the preliminary research measured on its trimmed kernel (270 / 856): the untrimmed kernel has more code to grow.
* **Built in:** 48 modules: netfilter and nftables, NAT and the flow table, PPP and PPPoE, the crypto of mac80211, `leds-gpio`. 9 stay modules: cfg80211, mac80211, mt76 (5) and `gpio-button-hotplug`, built outside the kernel tree. Kernel and squashfs together lost 65 KiB of flash; text + data + bss rose by 30 KiB (+460 kernel, −490 modules), but every module takes whole pages for its sections: on the QEMU bench `MemAvailable` after boot rose from 15976 to 18020 KiB (that build also had WireGuard built in). `NF_TABLES_BRIDGE`, on in the generic configuration, would have come in with nf_tables; as a module no package of the image installed it, so it is off.
* **The approved options** (debugfs with that of mac80211, magic SysRq, the BPF syscall and JIT, multipath routing, GPIO sysfs, USB, seccomp) took 267 KiB of kernel flash and 879 KiB of kernel RAM, and 84 KiB of module RAM (mac80211 without debugfs). Seccomp alone: kernel 4 KiB, `procd-seccomp` 12 KiB, kernel RAM 12 KiB. Bridge VLAN filtering and the xattrs of jffs2 and tmpfs stay ([section 10](#10-what-the-image-leaves-out)); VLAN filtering costs 13 KiB of flash and 41 KiB of RAM.
* **`TRIM_UNUSED_KSYMS`:** −207 KiB of kernel flash, −709 KiB of kernel RAM. The whitelist `a5v4-ksyms.txt` holds the 422 symbols that the modules of the router (366) and of the QEMU build (405, with `mac80211_hwsim` and `pcnet32`) take from the kernel; `build.sh` checks after every build that the kernel exports all symbols the image's modules need.
* **Debug information:** `CONFIG_KERNEL_DEBUG_INFO` does not switch it off on Linux 6.12, where the generic configuration selects `DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT`. A test build without the official `KERNEL_DEBUG_*` settings had the same image (5697 KiB) and kernel RAM (6447 against 6449 KiB). The information only goes to `vmlinux.debug` of the build tree; with `KALLSYMS` off it is what decodes the addresses of an Oops, so the seed keeps the official settings.
* **A trap of the build system:** a package keeps the dependencies of the configuration it was built with. `base-files`, built with `USE_SECCOMP`, kept pulling `procd-seccomp` into the image after seccomp was turned off. `build.sh` checks that every package of the image is selected and rebuilds the packages that pull in others.

**Decision:** `ALL_KMODS` off, `TRIM_UNUSED_KSYMS` with a whitelist, the permanent modules built in, the approved options off ([section 10](#10-what-the-image-leaves-out)) except bridge VLAN filtering and the xattrs, multicast routing on (off since 2026-11-06, with IPTV), hardening on ([section 9](#9-kernel-hardening)). Done on 2026-11-01.

## 4. IPv6

The build does not need IPv6, but the kernel cannot drop it without breaking the firewall:

1. **The build option is gone.** `config IPV6` is `def_bool y` in `config/Config-build.in` since [`832e7b8172`](https://github.com/openwrt/openwrt/commit/832e7b817221d288df76b763ca12c585365db5d8) ("build: always set CONFIG_IPV6", 2022: disabling it "breaks build"). `CONFIG_KERNEL_IPV6` follows it.
2. **firewall4 needs `kmod-nft-offload`, which depends on `@IPV6`** (`package/kernel/linux/modules/netfilter.mk`); it is the only hard `@IPV6` among the image's packages, the others use `+IPV6:`. With `IPV6` turned back into an option and switched off, the build silently picks the old `firewall` (fw3, iptables) as `uci-firewall`.
3. **The kernel has no `inet` tables without IPv6.** In Linux 6.12.112 `net/netfilter/Kconfig` has `config NF_TABLES_INET` with `depends on IPV6` (and `select NF_TABLES_IPV6`). fw4 always creates `table inet fw4` and the flowtable in it. A kernel without IPv6 builds fine, but the firewall, NAT and flow offloading do not start on the router. The test builds of the preliminary research had IPv6 off in the kernel; they were never booted, so this did not show.
4. **`config_generate` writes IPv6 settings** only when `/proc/sys/net/ipv6` exists (`ula_prefix`, `ip6assign`, the `wan6` interface with `proto dhcpv6`); without IPv6 in the kernel it writes none. With IPv6 in the kernel but without `odhcp6c`, `wan6` would stay in an error state.

| Option | Flash / RAM | Changes |
|---|---|---|
| **A.** No IPv6 in the kernel, patched netfilter | −108 KiB / −367 KiB | a kernel patch that lets `NF_TABLES_INET` build without IPv6 and puts the IPv6 branches of `nft_chain_filter.c`, `nft_reject_inet.c`, `nft_fib_inet.c`, `nf_flow_table_inet.c`, `nf_flow_table_ip.c` and `nft_flow_offload.c` under `IS_ENABLED(CONFIG_IPV6)`; `IPV6` an option again; `@IPV6` removed from `kmod-nft-offload`; the IPv6 rules removed from the default firewall configuration |
| **B.** IPv6 in the kernel, no IPv6 programs | 0 | `odhcp6c`, `odhcpd-ipv6only` and `luci-proto-ipv6` left out; `wan6`, `ula_prefix` and `ip6assign` removed on the first boot |
| **C.** No IPv6 and no fw4 | more than A | own nftables rules in `table ip`; no firewall pages in LuCI |

Without IPv6 the programs build smaller too: busybox drops `FEATURE_IPV6` (`default y if IPV6`). OpenWrt passes `-DNO_IPV6` to dnsmasq, but dnsmasq 2.93 no longer knows the option and always has IPv6 (`compile time options: IPv6` in its log on the router).

**Decision (2026-11-01): option A** — IPv6 out of the kernel and the programs. The patch is proven in QEMU first (fw4 tables, NAT, `reject`, flow offloading, dnsmasq, uhttpd and dropbear without IPv6). If it cannot work, option B, after a new decision. Option C is rejected (no firewall settings in LuCI).

**Implemented (2026-11-01):** `target/linux/generic/hack-6.12/950-netfilter-inet-tables-without-ipv6.patch`, `IPV6` an option again in `config/Config-build.in` (as before `832e7b8172`), `kmod-nft-offload` without `@IPV6`; the seed turns `IPV6` off.

* A test kernel without IPv6 showed what actually breaks, less than the list above: the inet NAT registration (`nf_nat_proto.c` registers the IPv6 NAT hooks for inet chains: compile error), the inet route chain (`nft_chain_route.c`: compile error), and the IPv6 calls of reject and fib in the inet family (`nft_reject_inet.c`, `nft_fib_inet.c`: link errors). `NFT_FIB_INET` also depended on `NFT_FIB_IPV6`. The flowtable (`nf_flow_table_inet.c`, `nf_flow_table_ip.c`, `nft_flow_offload.c`) and the filter chains (`nft_chain_filter.c`) build and link unchanged: `ipv6_find_hdr()` and the other helpers of `net/ipv6/exthdrs_core.c` are part of every kernel (`obj-y`), their IPv6 code just never sees a packet. inet chains still register their hooks for IPv6 too (`nf_register_net_hook()`), into arrays that exist without IPv6 and are never run.
* Image / kernel in flash / `root.squashfs` / kernel in RAM: 5569 / 1927 / 3608 / 6460 → **5377 / 1793 / 3536 / 6018 KiB** (−134 KiB of kernel flash and −442 KiB of kernel RAM with `-O2`; the preliminary research measured −108 / −367 at `-Os`). The image loses `odhcp6c`, `odhcpd-ipv6only` and `luci-proto-ipv6`; busybox and dnsmasq build without IPv6.
* A trap of the build: `luci-light`, built before with IPv6, kept pulling `luci-proto-ipv6` into the image (its dependency is `+IPV6:luci-proto-ipv6`); `build.sh` rebuilt it ([section 3](#3-size-of-the-kernel)).
* Another one, found on 2026-11-02: busybox without IPv6 has no `ping6` and `traceroute6`, but its install directory kept their links, so every image from this step on had both, answering `applet not found`. busybox installs a link for every applet and never removes one; `build.sh` now compares the busybox links of the image with `busybox.links` of the build and rebuilds busybox. The image cannot check this itself: OpenWrt builds busybox without its `busybox` applet, so `busybox --list` prints nothing.

On the QEMU bench: a ULA by SLAAC in the LAN, ping to the router over IPv6, `odhcp6c` on `wan6` (the bench now creates `wan6` the way `config_generate` does) and the IPv6 rules of fw4 *(bench)*. `MemAvailable` 90 s after boot: 15564, 15864 and 18760 kB in three runs (one image varies by about 3 MB between runs); the bench passes 53 checks.

**Decision reversed (2026-11-03): IPv6 is back, in the kernel and the programs.** The firmware is published, and some of its users get IPv6 from their ISP while others do not. Option A also needed a kernel patch, an edit of the build system and workarounds elsewhere: travelmate's `trm_wwan6`, the IPv6 listen addresses of uhttpd and the IPv6 rules removed on the first boot. Each of them had to be ported with every release. All of it is gone. The kernel fragment builds in what the patch did without (`NF_DEFRAG_IPV6`, `NF_LOG_IPV6`, `NF_REJECT_IPV6`, `NFT_FIB_IPV6`, `NFT_REJECT_IPV6`, like their IPv4 counterparts), and the image gets back `odhcp6c`, `odhcpd-ipv6only`, `luci-proto-ipv6` and the IPv6 of busybox. IPv6 alone cost +192 KiB of image, +134 KiB of kernel flash, +72 KiB of `root.squashfs` and +442 KiB of kernel RAM (the measurement above). The whole step of 2026-11-03 (IPv6, the VPNs as modules, AmneziaWG and DoH with HTTP/2 of libcurl, [sections 13](#13-vpn-wireguard-and-amneziawg) and [14](#14-encrypted-dns-doh)), `o2` profile, KiB:

| Image | Free for settings | Kernel in flash | `root.squashfs` | Kernel in RAM | Modules in the image |
|---|---|---|---|---|---|
| 5889 → **6401** | 1727 → **1215** | 1823 → 1934 | 4045 → 4431 | 6105 → 6483 | 9 → 16 (1086 → 1229) |

## 5. Compiler and flags

The speed of routing and Wi-Fi is set by kernel code (NAT, mac80211, mt76), so the main lever is `-O2` for the kernel, not the flags of the programs.

* **GCC.** OpenWrt 25.12.6 builds GCC 14.3.0 by default and offers 15.2.0 (`CONFIG_GCC_USE_VERSION_15`). 15.3.0 is in OpenWrt main through three commits; with `git cherry-pick -x` in this order they applied to `v25.12.6` without conflicts on 2026-10-31: `d8458334a7` ("toolchain: gcc: drop 110-Fix-MIPS-PR-84790.patch", fixed in GCC 15.1), `59c07e6053` ("toolchain/gcc: use configure option to disable TM clone registry"), `97424f9c86` ("toolchain: gcc: update GCC 15 to 15.3.0"). GCC 16 is not in OpenWrt. On 2026-12-02 main added two fixes of wrong code in ext-dce, the pass of GCC 15 that removes sign and zero extensions whose upper bits are never read; both landed on `releases/gcc-15` after 15.3.0 and are taken here (2026-12-03). `da1e6d9daf` (PR127367): of a call argument that spans several registers, only the first was marked live; o32 passes 64-bit values and small structures in register pairs. `15863887fd` (PR126426): a use in a vector mode such as V2HI counted only the bits of one element; V2HI is a mode of the DSP ASE that `-march=24kec` turns on, although GCC used no SIMD instructions in the code checked below. Both were found on other targets (RISC-V, aarch64); no wrong code from them is known in this image.
* **Flags for the 24KEc.** OpenWrt builds the programs with `-mips32r2 -mtune=24kc`. In GCC's table of MIPS cores (`gcc/config/mips/mips-cpus.def`) `24kc`, `24kec` and `34kc` share the pipeline model `PROCESSOR_24KC`; `-march=24kec` only adds the DSP ASE, which the compiler rarely uses. `-mno-branch-likely` stays (OpenWrt turns branch-likely off).
* **The DSP ASE** (2026-11-02). `-march=24kec` turns on `-mdsp` (DSP ASE revision 1: SIMD on 2 × 16 or 4 × 8 bits of a register, saturating and fixed-point arithmetic, three more multiply accumulators, indexed loads). The kernel of this SoC declares the DSP (`cpu_has_dsp 1` in `mach-ralink/mt7620/cpu-feature-overrides.h`) and saves its registers at every task switch anyway, and the 24KEc of QEMU has it too (`ASEs implemented: mips16 dsp`). Compiled with the image's own compile commands and only the optimisation and ISA flags replaced, GCC 15.3.0 used just the indexed loads `lwx` and `lbux` and, at `-O2`, a few multiply-accumulates on `$ac1`: libucode has 146–151 DSP instructions and 0.3 % less code, the bignum, ECP, SHA-256 and AES code of mbedtls 323–355 and 0.4–0.6 % less. MIPS16 code does not change at all (no DSP in MIPS16 mode). No source of the 113 packages the build compiles tests `__mips_dsp`, so nothing has DSP code of its own. A speed gain is expected well below 1 %; the risk is a code path of GCC that OpenWrt, which builds every MIPS target without `-mdsp`, rarely exercises.
* **The kernel ignores `CONFIG_TARGET_OPTIMIZATION`**: it uses `-march=mips32r2 -mtune=34kc` from `arch/mips/Makefile` (the same pipeline model), and `-O2` comes from `CONFIG_KERNEL_CC_OPTIMIZE_FOR_PERFORMANCE` (`small_flash` defaults to `-Os`). mac80211 and mt76 are built with the kernel's flags.
* **MIPS16.** `CONFIG_USE_MIPS16` (`toolchain/Config.in`, default `y`) builds the programs with `-mips16 -minterlink-mips16`: smaller, slower. A package opts out with `PKG_BUILD_FLAGS:=no-mips16` (`include/package.mk`).

Full builds, one package set and one trimmed kernel; each step adds one change to the one before:

* **GCC 15.3.0 instead of 14.3.0:** kernel −5 KiB, squashfs −21 KiB, kernel RAM −25 KiB. Measured again in this tree (2026-11-01) on the official package set (`reference.config` with GCC 15.3.0): image 5889 instead of 5953 KiB, kernel in flash 2067 instead of 2075 KiB, `root.squashfs` 3804 instead of 3828 KiB, kernel in RAM 7022 instead of 7056 KiB. With `ALL_KMODS` the out-of-tree USB Wi-Fi driver `kmod-rtl8812au-ct` does not build with GCC 15 (as in the AX3200 build); the seed leaves it out.
* **Kernel `-O2`:** +270 KiB of kernel and +62 KiB of Wi-Fi modules in flash; kernel RAM 5884 instead of 5028 KiB (+856), modules 1268 instead of 1100 KiB. This is the code that does NAT and Wi-Fi.
* **Programs without MIPS16:** +64 KiB at `-Os`; with `-O2 -march=24kec` another +233 KiB. Unpacked, busybox grows from 312 to 524 KiB, wpad from 612 to 1072 KiB, libucode from 134 to 178 KiB: about 0.7 MB more RAM for the code of the running programs (1774 instead of 1062 KiB for these three).
* **LTO + gc-sections:** −5 KiB without MIPS16; with MIPS16 the shared libraries fail to link (`R_MIPS16_26 … recompile with -fPIC`; bzip2 and elfutils needed `no-lto`).

| | Official 25.12.6 | `-O2` everywhere | Programs `-Os` + MIPS16 |
|---|---|---|---|
| Image, KiB | 5952 | 5184 | 4928 |
| Free for settings, KiB (of 7616) | 1664 | 2432 | 2688 |
| Kernel in RAM, KiB | ≈ 6900 | 5884 | 5884 |
| Modules in RAM, KiB | 1968 (73 modules) | 1268 (22) | 1268 (22) |
| Code of wpad + busybox + libucode, KiB | 1393 (+ libmbedtls 624) | 1774 | 1062 |

These builds had no IPv6 in the kernel, like option A of [section 4](#4-ipv6) (whose patch adds the `inet` code back, a few KiB). The `-O2` image was measured with LTO; without it squashfs is ≈ 5 KiB larger. The first release adds to it: travelmate with `curl` and `ca-bundle` (up to 692 KiB with `mbedtls`, less without TLS), the Russian translation of LuCI, `igmpproxy` and `udpxy`; it saves `ip-tiny`, `urngd` and the trimmed busybox applets. All of this is measured with the first builds.

The programs do not route packets. Of them, the responsiveness of the web interface depends mostly on ucode, on which LuCI runs; users on 4pda reported LuCI pages that took 30–40 s to load on this router.

**The two profiles** (2026-11-02, `build.sh --profile`; the kernel is the same in both, 1823 KiB in flash and 6105 KiB in RAM):

| | `hybrid` | `o2` |
|---|---|---|
| Flags of the programs | `-Os -mips32r2 -mtune=24kc`, MIPS16; ucode without | `-O2 -march=24kec -mtune=24kec`, no MIPS16 |
| Image, KiB | 5633 | 5889 |
| Free for settings, KiB (of 7616) | 1983 | 1727 |
| `root.squashfs`, KiB | 3779 | 4045 |
| Programs and libraries unpacked, KiB | 6639 | 8524 |
| busybox / wpad / dnsmasq / pppd, KiB | 305 / 820 / 223 / 239 | 513 / 1274 / 347 / 334 |
| netifd / procd / uhttpd / rpcd / libucode, KiB | 146 / 79 / 50 / 46 / 186 | 210 / 99 / 58 / 58 / 182 |
| hostapd / wpa_supplicant resident on the QEMU bench, kB | 3012 / 2648 | 3224 / 2792 |
| QEMU bench | 43 PASS | 43 PASS |

* ucode without MIPS16 costs 10 KiB of `root.squashfs` (3769 → 3779 KiB); libucode grows from 134 to 186 KiB unpacked.
* OpenWrt's own projects set `-Os` in their `CMakeLists.txt` (`ADD_DEFINITIONS(-Os …)`: ucode, libubox, uci, rpcd, uhttpd, netifd, ubox, cgi-io, jsonfilter, fstools, lucihttp, rpcd-mod-luci; mbedtls too), and it comes after the flags of the profile. In `o2` they are built at `-Os` without MIPS16, so the LuCI stack is not `-O2` in either profile; `-O2` reaches busybox, wpad, dnsmasq, pppd, curl, json-c and the like.
* `o2` leaves about as much free flash as the official image (1664 KiB), and its programs take 1.9 MB more unpacked: more page cache for the same work, which squashfs has to decompress again whenever memory runs short.
* `MemAvailable` 90 s after boot varied by about 3 MB between runs of one image on the bench, more than the difference of the profiles.

**Decision:** GCC 15.3.0, kernel `-O2`, no LTO. Two profiles of the programs are built: `o2` (`-O2 -pipe -mno-branch-likely -march=24kec -mtune=24kec`, no MIPS16; the recommendation of the preliminary research) and `hybrid` (`-Os` with MIPS16, ucode with `no-mips16`; the proposal of the review). The DSP ASE only in `o2` (2026-11-02): it changes no MIPS16 code. The release takes the one that wins the A/B on the router: the LuCI timing of `tests/router/luci-bench.sh` and in a browser, `MemAvailable`, the time of a WPA3 connection and of the boot. The forwarding path is the kernel's and the same in both. **2026-11-18 (the owner):** `o2` only, the profile measured on the router and released. `build.sh` loses `hybrid` and `--profile`, and ucode its `no-mips16`, which only mattered with MIPS16.

## 6. Wi-Fi driver fixes from mt76 master

OpenWrt 25.12.6 pins mt76 at `39c960c3` (`PKG_SOURCE_DATE:=2026-03-19`, `PKG_RELEASE:=3`) with 97 patches. `openwrt/mt76` master was at `0936617` on 2026-11-01, 470 commits later. Master targets Linux 6.18 and its mac80211, so the version cannot be raised as a whole; fixes are taken as patches, as in the AX3200 build.

**Selection (2026-11-01).** All 470 commits were checked for the code this router runs: `mt7603` (2.4 GHz, MT7628), `mt76x02` and `mt76x2` without the USB parts (5 GHz, MT7612E), and the common mt76 code these drivers actually call. 22 commits qualify. In upstream order they all apply without conflicts on top of `39c960c3` and the 97 patches of 25.12.6:

| What it fixes | Chip | Commits (`openwrt/mt76`) |
|---|---|---|
| Clients in power save (phones, U-APSD): traffic stuck until they woke up, retry storms, losses | MT7628 (`mt7603`) | `baac541` fix U-APSD service period termination · `56fe4e0` tell mac80211 when the PS queue has run empty · `276db24` restore hardware PS buffering after a service period · `5504bac` file buffered frames under the TID reported to mac80211 · `a374cac` don't drop short frames looped back on PS entry |
| A beacon SKB leak, a NULL dereference of the global WCID, MCU response length | MT7628 | `099844e` free beacon SKB on error · `c50f17e` initialize global station WCID · `5e697c3` validate MCU response length |
| Frames to sleeping clients dropped by the hardware; a race on the drop mask | MT7612E (`mt76x02`) | `4af6beb` clear the wcid drop mask for all powersave responses · `f75d4f0` serialise wcid drop mask updates |
| The BE queue stopped under load | MT7612E | `0d218af` keep A-MSDU subframe buffers at even addresses |
| Clients dropped broadcasts after a watchdog recovery; a kernel panic in that recovery | MT7612E | `558c6ae` sync the group key PN before a restart · `8127e3f` keep stations registered during watchdog recovery |
| Input checks | MT7612E | `f5dc427` report rx FCS errors to mac80211 · `0789c43` validate TX-status rate index before mac80211 handoff · `27a48ee` validate RX padding before use |
| Power save, races and leaks in the common code | both | `cf8a369` set the EOSP bit in the QoS header of the last released frame · `247c4d9` honour the more-data flag when releasing buffered frames · `0401792` fix out-of-bounds access in mmio copy helpers · `8f69e21` fix unlocked wcid check in mt76_tx_status_skb_add() · `b1bc93f` fix wcid->pktid corruption in mt76_wcid_cleanup() |
| **The station RSSI average was always 0** | both | `ed62359` feed the station RSSI average from the chain signals |

* **`ed62359`** matters for range: since `4550fb9e9810` the drivers no longer set `status->signal` before `mt76_check_sta()`, so the RSSI average was fed zeros. mt76x2 then set the gain of its receiver (AGC) from the −75 dBm fallback, and the dynamic sensitivity of mt7603 stayed at its default. Its author measured −75 → −54 dBm for the AGC input of an MT7662E and 0 → −41 dBm for the station average of an MT7603E.
* **An own fix for mt7603.** The same commit notes that "a separate bug" keeps the mt7603 sensitivity at 0; master has no fix. Since `f7e9be8` (2020, "add upper limit for dynamic sensitivity minimum receive power") `mt7603_false_cca_check()` only raises the sensitivity when `dev->sensitivity < -100 + dev->sensitivity_limit`, i.e. below −72 with the default limit of 28. The initial value is 0 ("off"), for which the condition is false, so the dynamic sensitivity of the 2.4 GHz radio never starts. The fix: `!dev->sensitivity || dev->sensitivity < -100 + dev->sensitivity_limit`. It needs `ed62359`, since a zero RSSI average resets the sensitivity to 0 as well. On the MT7622 of the AX3200 the working dynamic sensitivity halved the time the 2.4 GHz radio considered the channel busy (31 → 15 %) and reduced ping loss; the threshold never goes above the weakest connected client's RSSI − 15 dB. Tested on this router with an A/B on 2026-11-28 ([section 12](#12-tests-on-the-router)) and submitted as [openwrt/mt76#1198](https://github.com/openwrt/mt76/pull/1198) (Fixes `633348f2ca7e`, the kernel's hash of `f7e9be8`).
* **Left out, as code this router does not run:** `7ff2f29` (`mt76_reset_device()` is only called by mt7915 and mt7996); `f8b59ca` and its prerequisite `9a46d8d` (`MT_DRV_HW_PS_BUFFERING`, not in 25.12 and not used by these drivers); `b94b75e` (`mt76_get_rate_power_limits()` is not called by them); `0898393` (only drivers with `MT_DRV_HW_MGMT_TXQ`); `e053e8c` (an EEPROM chip ID of EcoNet SoCs); `c5a3bd9` (the LED define bug came with `d2b01fbc329b`, which is not in the pin; the Wi-Fi LEDs of this router are GPIO LEDs with `phy0tpt`/`phy1tpt` triggers); `7825972` (`CONFIG_PCIEASPM` is off, so `mt76_pci_disable_aspm()` writes the register itself); `8e1889a` (only wcid ranges with an offset, used by WED); `db39c8d`, `047558e` (USB and SDIO); commits to `channel.c` and `scan.c` (these drivers use the chanctx emulation of mac80211 and software scanning); MLO, WED, NPU, RRO and connac commits.
* **Already among the patches of 25.12.6:** `4979504`, `41b98d7`, `2ab6498`, `03644ac`.
* Hypothesis: the power save bugs on 2.4 GHz could explain a report on 4pda (February 2023, 22.03): speed tests fine, downloads below 10 Mbit/s. Only the router can tell.

**Decision:** the 22 commits and the own fix as `package/kernel/mt76/patches/03xx-*.patch` (each naming its upstream commit; `PKG_RELEASE` one higher than upstream's). Test the power save fixes with a phone, the sensitivity with a dev build that keeps debugfs. Done on 2026-11-02: `0300`–`0321` in upstream order, `0322` the own fix; they build for both targets, and the drivers load on the QEMU bench.

**Selection (2026-11-29).** Master moved from `0936617` to `10be1829` (2026-11-27), 248 commits. The same check of the code this router runs found 11 commits; all apply with `patch -p1 --fuzz=0` on `39c960c3` and the patches of the build, in upstream order as `0335`–`0345`. Four needed a change to apply (below); the others are verbatim, with `(cherry picked from commit …)`.

| What it fixes | Chip | Commits (`openwrt/mt76`) |
|---|---|---|
| After a GTK rekey on a station interface (WISP), frames of the new group key read as replays until their PN passes that of the old key: group addressed frames were checked against the per-TID counters that all group keys of the vif share. Each group key id and TID now has a counter of its own, and mt7603 marks a group addressed frame with its key id | MT7628 (`mt7603`) | `f79265b4` keep an RX replay counter per group key id and TID · `d5d79625` check the RX PN of group addressed frames |
| A group addressed frame whose RXWI named the group wcid of a vif was taken for a station; the station pointer derived from the vif index that follows the wcid was dereferenced | MT7612E (`mt76x02`) | `dd33d3d5` find no station for the group wcid of a vif |
| The PN of an A-MPDU frame was checked after the reorder buffer, outside its lock, so a frame released later could pass an earlier one | both | `aa7fc239` check the PN of a BA session frame at its release |
| The PN check covered CCMP keys only, and an IGTK or BIGTK installed on a wcid cleared its PN state; the other AES ciphers matter only to other drivers | both | `3c17c4d9` check the RX PN of CCMP-256, GCMP and GCMP-256 keys |
| The PN state of an MLD peer, and `mt76_wcid_primary()`; a prerequisite | both | `59b149d2` check the RX PN of an MLD peer once per peer · `2c84469c` account non-AQL frames per peer rather than per link, its `mt76.h` part only |
| A failed PSE reset was counted in the cumulative reset cause, which mixed it with the other causes and wrapped every third attempt | MT7628 | `40f70d42` track consecutive failed PSE resets |
| The QoS control field was read from every received frame; for frames that have none, the pointer reads payload bytes or runs past the frame | MT7612E | `945b8e4a` only read QoS control for QoS data frames |
| **Replaces `0323`:** on a failed channel config, the watchdog work is queued instead of called with `dev->mutex` held | MT7628 | `4cc2907f` avoid deadlock on failed channel config |
| **Replaces `0333`:** `mac_work` is queued again at the end of the driver's `set_channel` op | MT7612E | `281d2406` restart mac_work after a channel change |

* **`2c84469c`** is needed for `mt76_wcid_primary()`, which `59b149d2` and `f79265b4` call; its `tx.c` part (MLO non-AQL accounting) conflicts with `0328`–`0331`, so `0335` carries its `mt76.h` hunk only. `59b149d2` changes nothing for these drivers (no MLD); `3c17c4d9` keeps the PN state of a wcid when an IGTK or BIGTK is installed on it, which matters with 802.11w. Both are prerequisites of `f79265b4`.
* **Adaptations:** `0337` and `0343` (`mt76.h` hunks of `aa7fc239` and `f79265b4`) and `0344` (`d5d79625`) carry the struct context of 25.12; each says so with an `[adapted: …]` line.
* **`281d2406` against `0333`:** the upstream commit queues `mac_work` without the `MT76_STATE_RUNNING` check of `0333`. For `mt76x2e` the check does not matter: mac80211 configures a channel only while an interface is open, after `drv_start`, which queues `mac_work` and sets the state, and every stop cancels `mac_work` synchronously, so the re-queue cannot run on a stopped device.
* **Left out, common code this router does not reach:** hardware RX A-MSDU de-aggregation (`6a2f1454`, `9a522728`, `06025c1c`), EHT radiotap (`1a519350`, `6145ff0b`), 802.3 frames (`3115dbc9`), `mt76_reset_device()` (`2c2df658`, `112d59c5`), MCU command state (`07a4dccd`, `6362ceba`, `d33e3f3e`, `7dbec475`), connac firmware logging (`bc394ec4`), the PSD reroute of `MT_DRV_HW_MGMT_TXQ` drivers (`8096810d`), a debugfs `reset` replay (`0241c2bd`; no mac80211 debugfs in the release image), USB, SDIO, WED, NPU, ROC, CSA, scan and MLO commits, and the connac, `mt792x`, `mt7915` and `mt7996` commits. No functional change: `4d7f2bed`, `eab677ba`, `4fc934b0`.
* **`9571590b` and `331cd72f`, re-examined:** `9571590b` guards a wcid listed on another phy, and these drivers have a single phy. `331cd72f` closes a window in which a station could be listed for TX after its cleanup; mac80211 unpublishes the station and waits for an RCU grace period before `mt76_wcid_cleanup()`, every producer resolves the station inside an RCU read section, and the TX worker's re-add takes the same lock as the cleanup, so this build has no such window.

**The router check (2026-11-29).** Flashed with the settings kept: both radios on their channels, every client back, `lsmod` complete, no `Unknown symbol` or mt76 warning, WAN, `wg0` and DoH working, the configuration unchanged. The router drove the traffic itself (`udpblast` at 20 Mbit/s to the 5 GHz client, large and light pings on both bands): no ping lost. GTK rekeys ran through `wpa_group_rekey=120` (`hostapd_cli rekey_gtk` needs `CONFIG_TESTING_OPTIONS`). Duplicate ping replies after the rekeys, compared on r3 and on this image with one procedure (12.5 min of four large pingers, 6–7 rekeys, a capture on `phy1-ap0`): 9 duplicates on r3, 7 here, 0 % loss on both; every duplicate had two replies with consecutive IP IDs to one request, so the client answered twice. Not tested: the WISP client (where `d5d79625` matters most), an upload from a client under load (`aa7fc239`), long runs, other units.

**Decision (2026-11-29):** drop `0323` and `0333`, add the 11 commits as `0335`–`0345`. The series applies with `--fuzz=0`, both targets build, the drivers load on the QEMU bench without unknown symbols, and the router check passed; the duplicate replies are the client's, on r3 as well.

**Selection (2026-12-09).** Master moved from `10be1829` to `ddead0a7` (2026-12-06), 46 commits, and `pending` was at `e64dbfa6` (2026-12-08). The same check of the code this router runs found ten commits, taken as `0346`–`0355`: master first in its history order, then `pending` in its own. All apply with `patch -p1 --fuzz=0` on `39c960c3` and the 140 patches of the build; two needed a change (below), the others are verbatim, with `(cherry picked from commit …)`.

| What it fixes | Chip | Commits (`openwrt/mt76`) |
|---|---|---|
| In a busy place the radio could stop sending broadcast frames and beacons (upstream saw its client count fall to a few), and only a restart helped: a full reset after 100 beacon intervals without a broadcast TX status. The watchdog timeout first becomes a parameter of `mt7603_watchdog_check()` | MT7628 (`mt7603`) | `a351c3b95d58` provide the timeout trigger to `mt7603_watchdog_check` · `f528339a243f` add dead broadcast recovery |
| A NULL dereference in `mt76_tx()`: it tested `wcid` for NULL before `ieee80211_get_tx_rates()`, then used it unconditionally for the pending queue and the WCID table | both | `2ca4d4280cdd` fix possible NULL access in `mt76_tx` |
| A TX-status walk past the head buffer of a non-linear skb (`skb->len` instead of `skb_headlen()`), and an RX frame whose header gap runs past its end (`BUG()` in `__skb_pull()` or a write before `skb->head`) | MT7628 | `58ddfd207ac0` fix out-of-bounds read in `mt7603_mac_add_txs` · `fb0482815d3b` drop RX frame with a header gap past its end |
| An MTD reference leaked when the EEPROM device tree property is short | both | `ad61d0142cf3` fix MTD reference leak in `mt76_get_of_data_from_mtd()` |
| The RX PN state of a new pairwise key was written while RX checked it | both | `cdb5300c26e0` set up the RX PN state of a pairwise key under `rx_lock` |
| The 5 GHz station interface (WISP) drops the group addressed frames of a new GTK after a rekey: mt76x02 gives a group frame the group wcid of the vif, all group keys of the vif shared its per-TID counters, and the new key's frames read as replays until their PN passed the old key's. The frame now carries `status->group` and its key id (from the CCMP header) and is checked against the group PN counters of that key id, which `0343` keeps per key id and TID; this is the mt76x2 side of `d5d79625` (`0344`) | MT7612E (`mt76x02`) | `55797bf6b948` mt76x02: check the RX PN of group addressed frames · `fe35e552e4b6` check a group frame only against the counters of its key |
| TX status fields left over from the control data were read by mac80211 as status flags, ACK signal and airtime | both | `fae026e50ccd` clear the TX status fields left over from the control data |

* **Adaptations:** `0348` and `0354` carry the context of 25.12, each with an `[adapted: …]` line. `2ca4d42`: upstream has `struct mt76_dev *dev = phy->dev;` in `mt76_tx()` where 25.12 does not; only the context differs. `fe35e55`: in `pending` the earlier `db66b9a` had added `rx_mgmt_pn` lines to the `skip_hdr_check` hunk; the patch applies the change of the hunk alone, without anything of `db66b9a`.
* **Left out:** `67c4a20` (only for MTD as a module; here it is built in), `b8dadd9` (fixes the MCU command series of 2026-11-24, which the build does not carry; mt7603 fails to load its firmware without that series), `eca8d9cd` (WED only), `77c0a0a` and `a28d4a3` (together they leave the queue of a Disassociation as it is), `60de653`, `f81fb50`, `c75009f` (only drivers with `MT_DRV_HW_PS_BUFFERING`: mt7915, mt7996), `6a83b70` (devices with one hw per band), `db66b9a` (only frames a driver marks; these drivers mark none), `0a13026` (a return value no driver here uses).
* **From `pending`:** `0351`–`0355` are five commits of Felix Fietkau's `pending` branch. He rebases it, so the hashes may change there; each patch names its commit as of `e64dbfa6` and its subject, and the drop check (UPGRADING.md 1.2) goes by the subject.
* **Premises checked on the patched tree:** `rx_check_pn` is *not* gone after `0354` — the commit removes the `mt76_key_is_bip()` helper and stops a group key from touching the pairwise state, but the field still gates the pairwise check (`mt76.h:420`, `mt76.h:1602`, `mac80211.c:1366`); `pending` at `e64dbfa6` still has it too. `MT_DRV_KEEP_REPLAYED_STA` does not exist in this tree: `0241c2bd` (2026-11-21, after the pin) adds it for mt76x0/x2, so it changes nothing here. The patches share files with `0326`–`0331`/`0334` (`mac80211.c`, `mt76x02_mac.c`, `mt76.h`) but no function: the ten touch `mt7603_watchdog_check()`, `mt7603_mac_work()`, `mt7603_pre_tbtt_tasklet()`, `mt7603_update_beacon_iter()`, `mt7603_pse_reset()`, `mt7603_mac_watchdog_reset()`, `mt76_tx()`, `mt7603_queue_rx_skb()`, `mt7603_mac_add_txs()`, `mt7603_mac_fill_rx()`, `mt76_get_of_data_from_mtd()`, `mt76_wcid_key_setup()`, `mt76x02_mac_process_rx()`, `mt76x02_vif_init()` and `mt76_check_ccmp_pn()`, none of which `0326`–`0331` (delay interrupts, TX cleanup and status poll of mt76x02) or `0334` (`mt76_sw_scan()`) change.

**The builds (2026-12-09).** Both targets build: the router image at `6619433` bytes, unchanged; `root.squashfs` grows by 804 bytes to `4591386`; the modules `mt76.ko` `756764 → 758776`, `mt7603e.ko` `497640 → 498992`, `mt76x02-lib.ko` `457384 → 458172`, `mt76x2-common.ko` and `mt76x2e.ko` unchanged; the kernel in RAM stays 6432 KiB. `TRIM_UNUSED_KSYMS` needed no new symbol. **The QEMU bench** (`bench-1.log`, 2026-12-09): 102 PASS, no FAIL, no skip — the same totals as the branch before the patches. The checks of this task pass: no unknown kernel symbols, both Wi-Fi drivers load, no kernel Oops, BUG or panic (also after the reboot), and a WPA2 client associates with the access point; the `delay_int` and `tx_opt` checks still behave as documented, and the Wi-Fi ACS checks pass with `0334` in place. The real radios and the faults these patches fix need the router, which is still read-only.

**Decision (2026-12-09):** take the ten commits as `0346`–`0355`; the owner decided to take everything that can improve this build on this hardware. The series applies with `--fuzz=0`, both targets build, and the drivers load on the QEMU bench. The router check (the beacon recovery, no false resets in a quiet household, and a WISP client through a GTK rekey on 5 GHz) is still to come; the router is read-only until about mid-January 2027.

## 7. Wi-Fi client and access point (WISP)

* Both drivers allow a client and access points on one radio, on one channel only: `mt7603` up to 4 interfaces, `mt76x02` up to 8, both `num_different_channels = 1` (`mt7603/init.c`, `mt76x02_util.c` at `39c960c3`). The client needs `wpa_supplicant`, hence a `wpad-basic*` variant and not `hostapd-*` ([section 2](#2-size-of-the-programs)).
* On one radio every packet goes over the air twice and the throughput roughly halves. Receiving on one band and sharing on the other avoids this; the Ethernet ports do not limit this path, the CPU does (NAT, mac80211, mt76).
* When the upstream network disappears, `wpa_supplicant` scans the channels, and the access points of the same radio stop.
* Routed mode: the client interface goes into the `wan` firewall zone, then NAT works as usual. `relayd` is only needed for one subnet shared with the upstream router.
* **travelmate 2.4.9** (packages feed `093d551675`) handles uplink loss, switching between known networks and captive portals. It depends on `iwinfo`, `jshn`, `jsonfilter`, `curl`, `ca-bundle`, `rpcd`, `rpcd-mod-rpcsys`; `luci-app-travelmate` adds `luci-lib-uqr`. The preliminary research measured +692 KiB of squashfs with `curl`, `mbedtls` and `ca-bundle`. travelmate uses `curl` for its captive portal check, by default against `http://detectportal.firefox.com`; a libcurl without TLS (`LIBCURL_NOSSL`) keeps that check and drops `mbedtls`, only the login to HTTPS captive portals would fail. `ca-bundle` stays a hard dependency either way.
* travelmate recreates the client interface often; the interface returns to the fw4 flowtable with its own `ifup` ([section 8](#8-routing-acceleration-and-iptv)).
* **Automatic channel selection** (`channel auto`): the first test on 2026-11-03 logged the missing noise floor hundreds of times, and the 5 GHz radio came up 34 s later at boot ([section 12](#12-tests-on-the-router)); see [section 19](#19-automatic-channel-selection) for the causes and fixes. The default channels stay as they are until decided after ACS-TUNE.
* **Setup** (QEMU bench, 2026-11-02). travelmate stays idle until its Interface Wizard (LuCI, `/etc/init.d/travelmate setup`) has run: without `trm_iface` the service logs "please use the 'Interface Wizard'" and stops. The wizard turns travelmate on and creates `trm_wwan` (DHCP, metric 100) in the WAN zone, and with it `trm_wwan6` (DHCPv6 on `@trm_wwan`), which this image cannot run: netifd runs it as `none`, and LuCI shows "Unsupported protocol type" with a link to the package manager the image does not have. When `trm_wwan` exists already, the wizard only turns travelmate on (it still adds the name `trm_wwan6` to the WAN zone). Turned on without uplinks, travelmate does not scan (the radio loop of `f_main()` skips radios without uplinks unless `trm_autoadd` is on); it scans when the uplink is lost, and then the access points of that radio pause. A feed patch (2026-11-02) created `trm_wwan6` only with IPv6 in the kernel (`/proc/sys/net/ipv6`, the test `config_generate` uses for `wan6`) and added it to the zone only when it existed. With IPv6 back (2026-11-03, [section 4](#4-ipv6)) `trm_wwan6` runs, and the patch is gone; the bench runs the wizard.
* **WPA3** (2026-11-02). `wpad-basic-mbedtls` instead of `wpad-basic`, since `mbedtls` is in the image for libcurl anyway. The 5 GHz access point gets WPA2/WPA3 mixed mode (`sae-mixed`, PMF optional) where `hostapd -vsae` reports SAE; 2.4 GHz stays WPA2. The WISP client can now also join networks that are WPA3 only.
  * CPU: only a connection costs more, through the SAE handshake (P-256 arithmetic of mbedtls in hostapd). The traffic is CCMP in the hardware of both radios, as with WPA2. Of PMF, the unicast management frames use the hardware key; the group management frames (BIP-CMAC) are left to mac80211 in software (`mt7603_set_key()` and `mt76x02_set_key()` do not take `AES_CMAC`), and they are rare. The time of a handshake on the 575 MHz CPU is to be measured on the router.
  * Clients: WPA3 is mandatory for Wi-Fi certification since July 2020; Android 10, iOS 13 and Windows 10 1903 (with a driver that supports it) have it. Older devices, TVs and media players among them, often have WPA2 only, also on 5 GHz: WPA3 only would lock them out of 5 GHz, mixed mode lets them join with WPA2. A WPA2 handshake of such a device can still be attacked offline, so the password matters as before.
  * Risk: an attacker in range can make the router compute SAE with forged requests; hostapd answers with anti-clogging tokens beyond a few open handshakes.
  * QEMU bench (`mac80211_hwsim`): a WPA2 client and a WPA3-only client (`sae`) associate with a `sae-mixed` access point; `77_wireless` run with the bands of the router gives 2.4 GHz `psk2+ccmp` and 5 GHz `sae-mixed`. Memory of the running processes (`RssAnon` / `VmRSS` of `/proc/<pid>/status`; the kernel has no `smaps_rollup`): hostapd 456 / 2196 → 560 / 2888 KB, wpa_supplicant 412 / 2240 → 436 / 2588 KB (private / resident). Most of the growth is the code of mbedtls, file pages that both processes share and that the kernel can drop and read again from flash. `MemAvailable` 90 s after boot moved more than that between two runs of one image (15.2 and 18.4 MB), so it cannot show the difference. Rebooting with WPA2 or WPA3 on the access point and the client took the same time.

**Decision (2026-11-01):** travelmate with `luci-app-travelmate` and its translation instead of an own watchdog script, since it fits (the free space stays at about the official 1.7 MB in the worst case). Measure libcurl with and without TLS. Recommend receiving and sharing on different bands. Measured in the packages step: 598 KiB of `root.squashfs` with libcurl over mbedtls, without HTTP/2, zlib, FTP and `file://` ([section 2](#2-size-of-the-programs)); the image has 1983 KiB free.

## 8. Routing, acceleration and IPTV

**No hardware NAT, one core.** OpenWrt has no hardware flow offloading for this SoC: the Ethernet driver of ramips (`target/linux/ramips/files/drivers/net/ethernet/ralink/`) offers no `ndo_setup_tc` and no PPE support. Software flow offloading (`flow_offloading='1'`, `kmod-nft-offload`) is the fast path. With one core, packet steering and `irqbalance` have nothing to spread the load to.

| Unit | Available | State |
|---|---|---|
| Ethernet (`rt5350-eth`) | RX checksum offload, GRO (`napi_gro_receive`), BQL, 1024 DMA descriptors | on |
| Ethernet | TX checksum offload, scatter-gather, TSO, VLAN tag insertion | not enabled by the driver for this SoC (`hw_features = NETIF_F_SG \| NETIF_F_RXCSUM`; the kernel drops SG without TX checksums); whether the hardware has them is undocumented. The VLANs of `eth0.1`/`eth0.2` are tagged in software |
| Crypto | no crypto engine | WireGuard uses the MIPS assembler ChaCha20 and Poly1305 (`kmod-crypto-lib-chacha20/mips32r2`, `kmod-crypto-lib-poly1305/mips` in `crypto.mk`) |
| Wi-Fi, both radios | CCMP in hardware, A-MPDU, airtime fairness with AQL, management frame protection | on |
| Wi-Fi 5 GHz (MT7612E) | LDPC, TX/RX STBC, short GI 20/40/80, VHT MCS 0–9 2×2, TX A-MSDU | on: the wifi scripts enable what the driver advertises (`ldpc:1`, `tx_stbc:1`, `rx_stbc:3`, `short_gi_*:1`, `max_amsdu:1` in `mac80211.sh`) |
| Wi-Fi 2.4 GHz (MT7628) | STBC, short GI; no LDPC advertised; TX A-MSDU off on purpose (`max_tx_fragments = 1`, PSE hangs) | on as far as available |
| Beamforming | supported by the MT7612E, not implemented by `mt76x2` (nor `mt7603`) | not available |
| Kernel | no SMP, `PREEMPT_NONE`, `HZ=100`, no FPU emulation | as OpenWrt sets them |

**Candidates to measure:** `JUMP_LABEL` (off in OpenWrt, supported on MIPS: static keys of the packet path become patched no-ops instead of a memory read per packet); GRO on `eth0` on or off (without TX checksum offload merged packets are segmented and checksummed in software again); flow offloading coverage of a PPPoE WAN, WireGuard and the WISP client.

**Wi-Fi in the flowtable** (QEMU bench, 2026-11-02). Linux 6.12 removes a device from a flowtable when it goes away and never adds it back (`nf_tables_flowtable_event()` handles only `NETDEV_UNREGISTER`; 6.16 binds returning devices by name, "netfilter: nf_tables: Respect NETDEV_REGISTER events"). On the AX3200 the recreated access points (`wifi reload`, changed settings) dropped out until the next firewall reload, since with hardware offloading fw4 puts the ports of the bridge into the flowtable (`resolve_hw_offload_devices()`), and its build reloads the firewall from a hotplug script. With software offloading, the only kind this SoC has, fw4 puts the devices of the zones themselves into it (`resolve_offload_devices()`): `br-lan`, the WAN device, `pppoe-wan`, `wg0`, the WISP client interface. The access points are ports of `br-lan`, which a Wi-Fi restart does not recreate; their traffic takes the fast path at the ingress of `br-lan`. On the bench the flowtable held `{ "br-lan", "eth1" }` before and after `wifi down; wifi up`. A client interface in the WAN zone is recreated, but its `ifup` makes OpenWrt reload the firewall (`/etc/hotplug.d/iface/20-firewall`): in two restarts it was back about a second after its interface came up, before the client had associated. PPPoE and WireGuard return the same way.

**What the hardware cannot do** (a search of 2026-11-06 for patches and builds for these chips):

* **No checksums, scatter-gather or TSO on transmit, no hardware NAT.** MediaTek's own Ethernet driver for its SDK (`raeth`, as kept in Padavan, [rt-n56u](https://github.com/andy-padavan/rt-n56u/tree/master/trunk/linux-3.0.x/drivers/net/raeth)) counts the MT7628 with the RT5350 as a "switch DMA engine" (`RAETH_SDMA` in `ra_compat.h`): RX checksums only, the TX checksum, scatter-gather, TSO and VLAN insertion are left out for it, as in OpenWrt's driver. Padavan's hardware NAT covers the MT7620 and MT7621, not the MT7628. The software path of this build is the only one.
* **No overclocking.** No documented way to run the MT7628/MT7688 above its 575–580 MHz was found.
* **The upstream DSA driver of the MT7628 switch** (Linux 7.2, 2026) is for a later kernel and has no bridge offloading; nothing to gain here.
* **Interrupt moderation exists upstream.** The mainline `mtk_eth_soc` driver, which supports the MT7628, moderates its interrupts dynamically through the PDMA delay interrupt (`e9229ffd550b`, net DIM; fixed for the MT7628 in `430bfe057612`). OpenWrt's `ralink` driver of this target writes 0 to `FE_REG_DLY_INT_CFG`: one interrupt per received batch.
* **No tuned build for this router** turned up; Padavan supports MT7628 boards with MediaTek's own Wi-Fi drivers on its 3.x kernel, which cannot be carried over to OpenWrt.

**SQM** is not among the requirements. The preliminary research expects that this CPU cannot shape 100 Mbit/s; this is not measured. On the AX3200 software flow offloading worked together with SQM.

**IPTV** (in the image from 2026-11-01 to 2026-11-06, decision below). Multicast routing (`KERNEL_IP_MROUTE`, an OpenWrt default) needs a proxy daemon in the image, since nothing can be installed later. ISPs that hand IPTV to a set-top box over its own VLAN need none, only the switch settings (LuCI → Network → Switch).

* `igmpproxy` (packages feed): the usual choice of the OpenWrt wiki and of the guides for routed IPTV; configured over UCI (`quickleave`, upstream `wan`, downstream `lan`), no LuCI page. Its package enables it with that configuration, and its init script then opens the firewall for IGMP and multicast from the WAN.
* `udpxy` (packages feed, `luci-app-udpxy` with a Russian translation): turns multicast into HTTP unicast for players on Wi-Fi, phones and TVs; disabled by its own configuration.
* **The configuration of the `igmpproxy` package does not work with the default LAN** (found on the QEMU bench, 2026-11-01): its upstream (`wan`) carries `list altnet 192.168.1.0/24`. igmpproxy assigns an IGMP report to the interface with the longest matching subnet among the own subnets and altnets of all interfaces, the first one on a tie (`getIfByAddress()` in `ifvc.c`); the LAN subnet of the upstream's altnet ties with that of `br-lan`, so the reports of LAN clients count as coming from the upstream and are ignored (`Membership report was received on the upstream interface`), and no stream is forwarded. With `altnet 0.0.0.0/0`, the usual IPTV setting (the sources of IPTV are rarely in the WAN subnet), a stream from the WAN reaches a LAN client. udpxy is not affected; it needs a firewall rule that accepts multicast UDP from the WAN to the router itself.
* `omcproxy` (base, `luci-app-omcproxy`): OpenWrt's own IGMPv3/MLDv2 proxy, rarely used for IPTV; its strength is IPv6.
* Multicast over Wi-Fi goes at a basic rate. OpenWrt turns on multicast-to-unicast for access points by default, but it only takes effect with IGMP snooping on the bridge (`igmp_snooping` of `br-lan`, off by default; `CONFIG_BRIDGE_IGMP_SNOOPING` is in the kernel).

**Decision:** software flow offloading on by default; the flowtable hotplug script of openwrt-ax3200 is not needed (2026-11-02, above); no packet steering, `irqbalance` or SQM. `JUMP_LABEL` and GRO by measurement. IPTV (2026-11-01): `igmpproxy` and `udpxy` with `luci-app-udpxy`, both off until IPTV is set up; left out on 2026-11-06 (below). The first-boot defaults (2026-11-02, `files/etc/uci-defaults/99-a5v4-defaults`) turn on flow offloading, disabled `igmpproxy` with its upstream `altnet 0.0.0.0/0` until 2026-11-06, and let the WAN zone and the global defaults drop instead of reject ([section 9](#9-kernel-hardening)).

**Decision (2026-11-06): no IPTV.** The owner: ISPs hand out their own routers and set-top boxes for IPTV; it comes back if users ask for it. Out: `igmpproxy`, `udpxy`, `luci-app-udpxy` with its translation, the first-boot default of `igmpproxy`, and the multicast routing of the kernel for IPv4 and IPv6 (`KERNEL_IP_MROUTE`, `KERNEL_IPV6_MROUTE`: nothing else in the image routes multicast). Measured against the image with GRO off (`o2`): the image 6401 → 6337 KiB (1279 KiB free for settings, 64 more), `root.squashfs` 4431 → 4390 KiB, the kernel 1935 → 1919 KiB in flash and 6484 → 6429 KiB in RAM (the code of multicast routing; the two programs were off and took no RAM).

* **Lost:** multicast IPTV of the ISP behind the router (a set-top box in routed mode, `udp://` playlists on a PC or TV) and udpxy for players on phones and TVs over Wi-Fi. With no package manager in the image, a user cannot add them.
* **Not affected:** a set-top box on its own VLAN or port (LuCI → Network → Switch), IPTV over the internet (the apps of ISPs and services), and multicast inside the LAN (mDNS, SSDP, DLNA, casting), which the bridge carries without routing.
* IGMP snooping of `br-lan` stays off, as OpenWrt has it: without streams from the WAN, multicast-to-unicast of the access points has little to carry.
* The QEMU bench checks that the kernel has no multicast routing and that no multicast from the WAN reaches a LAN client that joins a group; its checks of `igmpproxy` and `udpxy` stay for an image that carries them again, which also needs the `altnet 0.0.0.0/0` above.

## 9. Kernel hardening

**Threat model (2026-11-01):** attacks from the WAN and from Wi-Fi clients that are not authorised; the LAN and authorised Wi-Fi clients are trusted. Both untrusted sides reach kernel code (frame parsing in mac80211/mt76 before authentication, the network stack, PPPoE, WireGuard) and services that drop root (wpad runs as `network`, dnsmasq as `dnsmasq`), where the kernel is the second barrier. Fixes in [section 6](#6-wi-fi-driver-fixes-from-mt76-master) of out-of-bounds accesses in RX parsing and copy helpers show the kind of bug this covers.

| Option (OpenWrt default for ramips) | What it does | On the forwarding path |
|---|---|---|
| `STACKPROTECTOR` (kernel, regular) | a canary in functions with local buffers stops a stack overflow | slightly |
| `FORTIFY_SOURCE` (kernel) | bounds checks in `memcpy`/`strcpy` and the like | barely (mostly at compile time) |
| `HARDENED_USERCOPY` | bounds checks of copies between programs and the kernel | no (only for traffic to the router itself) |
| `SLAB_FREELIST_HARDENED` | obfuscated freelist pointers of the slab allocator | slightly (every `sk_buff` allocation and release) |
| `SLAB_FREELIST_RANDOM` | random order of objects in a new slab page | no |
| `SCHED_STACK_END_CHECK` | detects a kernel stack overflow on a task switch | no |
| Programs: stack protector, `_FORTIFY_SOURCE=1`, full RELRO | the same for wpad, dnsmasq, pppd, udhcpc, curl | no (programs do not forward packets) |

**PIE of the programs.** `small_flash` targets build without PIE by default (`PKG_ASLR_PIE_NONE` in `config/Config-build.in`), but the official buildbot sets `CONFIG_PKG_ASLR_PIE_REGULAR=y` (`config.buildinfo` of 25.12.6): the official image has PIE, and with it randomised code addresses, for the packages marked `PKG_ASLR_PIE_REGULAR:=1`, which are the network-facing daemons: wpad (`hostapd`), dnsmasq, pppd, dropbear, uhttpd, rpcd, ubus and procd. These are the programs the threat model exposes (DNS answers and PPP from the WAN, Wi-Fi frames before authentication). PIE costs flash and some speed of these programs on MIPS, none on the forwarding path: without it `root.squashfs` is 104 KiB smaller and the daemons take about 320 KB less RAM ([section 2](#2-size-of-the-programs)). The randomisation has 8 bits on this kernel (`ARCH_MMAP_RND_BITS=8`, 256 load addresses). procd stops restarting a service after 5 crashes within an hour (`respawn` 3600 5 5 in `procd.sh`), so guessing the address of dnsmasq, wpad, dropbear or uhttpd by crashing it fails; netifd restarts pppd without such a limit. **Decision (2026-11-02):** PIE stays; turning it off is a candidate if the space runs short.

**The WAN firewall** (2026-11-02, as in openwrt-ax3200). The WAN zone and the global defaults (interfaces in no zone) drop instead of reject: a closed port gives no answer at all. Only a policy still at the stock `REJECT` changes, so that a configuration kept from another firmware keeps its own choice. Ping from the WAN stays answered (OpenWrt's `Allow-Ping`, kept by openwrt-ax3200 too): what the WAN can reach is decided by the open ports, and there are none; ICMP errors that TCP needs (fragmentation needed) belong to existing connections and pass as related traffic either way; ping lets the ISP and the owner check the line. Also from openwrt-ax3200 (2026-11-02): `drop_invalid` (without it, packets that conntrack marks invalid leave the LAN through the WAN without NAT, with their LAN source address) and SSH only on the addresses of the LAN interface (`dropbear` `Interface 'lan'`); through WireGuard the router stays reachable at 192.168.1.1, which the bench checks. dropbear then starts only once the LAN has its address: on the bench 3–6 s after `lan` is up, instead of before it.

Not present anyway: KASLR and `VMAP_STACK` (off in the generic configuration), `STRICT_KERNEL_RWX` and kernel stack offset randomisation (not supported on MIPS); seccomp is left out ([section 10](#10-what-the-image-leaves-out)). Patch `977` (taken ahead of Linux 6.12.113 for CVE-2026-98432, `kfree_rcu` on shared IPv4 options in TCP SYN handling) fixes a race that is practically unreachable on this CPU because the MT7628 has one core, no `SMP`, `PREEMPT_NONE` and no `MPTCP`, and was taken only because the fix is two lines.

Cost: turning the kernel hardening off (usercopy, freelist, stack protector) saved 9 KiB of flash and 25 KiB of RAM in the test builds. On the AX3200 (aarch64, a partly different set) it saved ~5 % CPU per Gbit/s from LAN to Wi-Fi and nothing in the other direction, at the same throughput.

**Decision:** the hardening stays. An A/B on the router of `SLAB_FREELIST_HARDENED` and the kernel stack protector, the two options on the forwarding path, in the CPU-bound paths decides whether they go.

## 10. What the image leaves out

Decided on 2026-11-01. Against the official image of 25.12.6 for this router (the manifest of `ramips/mt76x8` plus `kmod-mt76x2`).

**By the requirements of the build:**

| Packages or options | What is lost |
|---|---|
| `apk-mbedtls`, `luci-app-package-manager` | installing and removing packages; System → Software. Any change of the set is a new firmware |
| `openwrt-keyring`, `usign` (no `SIGNED_PACKAGES`), `zlib` | nothing: keys and signature checks of package repositories; `zlib` was only needed by apk |
| ~~`odhcp6c`, `odhcpd-ipv6only`, `luci-proto-ipv6`, `kmod-nf-conntrack6`, `kmod-nf-log6`, `kmod-nf-reject6`, IPv6 in the kernel~~ | **taken back (2026-11-03):** IPv6 is in the image again ([section 4](#4-ipv6)) |
| Compatibility with the official kmods (`ALL_KMODS` off, `TRIM_UNUSED_KSYMS`) | no kernel module can be added without rebuilding the firmware |
| telnet | nothing: not in the official 25.12 image either |

**Proposed and approved:**

| Packages or options | What is lost |
|---|---|
| `attendedsysupgrade-common`, `luci-app-attendedsysupgrade` | updates through OpenWrt's online service, which would install plain OpenWrt anyway; updates go through System → Backup / Flash Firmware, and since 2026-11-17 through the update page of the build ([section 17](#17-firmware-updates-from-luci)) |
| `luci-ssl`, `px5g-mbedtls` | LuCI over HTTPS with a self-signed certificate; HTTP in the LAN, remote access through WireGuard |
| `uclient-fetch`, `libuclient`, `libustream-mbedtls` | `wget` on the router; `curl` of travelmate takes its place, also for the update check ([section 17](#17-firmware-updates-from-luci)) |
| ~~`wpad-basic-mbedtls` → `wpad-basic`~~ | **taken back (2026-11-02):** `mbedtls` came back with travelmate, and WPA3 costs 17 KiB with it ([section 7](#7-wi-fi-client-and-access-point-wisp)) |
| `libmbedtls`, `ca-bundle` | HTTPS on the router; `ca-bundle` returns with travelmate, `mbedtls` only with a TLS libcurl |
| `urngd` | little on Linux 6.12, whose `getrandom()` gathers jitter entropy itself; check the first boot |
| `procd-seccomp` and kernel seccomp | nothing today: no service of the image sets a seccomp policy (in the tree only `umdns` does). Measured (2026-11-01): 16 KiB of flash (kernel 4, `procd-seccomp` 12) and 12 KiB of kernel RAM. The plan of 2026-11-01 kept seccomp below 32 KiB, the approved list removes it; stays off (2026-11-02), since it would protect nothing |
| `rpcd-mod-rrdns` (if 8 KiB or more) | host names instead of addresses in LuCI's connection list |
| busybox applets `brctl`, `mkswap`, `swapon`, `swapoff`, `taskset` (2026-11-02, [section 2](#2-size-of-the-programs)) | nothing on this router: netifd makes the bridges, there is no swap and one core |
| `ip-tiny` not added: busybox `ip` | the full `ip` of iproute2 (`ip -br`, `ip -j`, finer `ip rule`/`ip route` options) |
| Kernel: debugfs and mac80211 debugfs | the Wi-Fi driver's diagnostics in `/sys/kernel/debug` (dev builds keep them) |
| Kernel: magic SysRq | emergency SysRq commands |
| Kernel: BPF and BPF JIT | nothing: no BPF program in the image |
| Kernel: multipath routing | load balancing over two uplinks (mwan3) |
| Kernel: POSIX ACL, GPIO sysfs, USB (`USB_SUPPORT`, `PHY_RALINK_USB`) | nothing: LEDs through `leds-gpio`, no USB port on the board. POSIX ACL went with `ALL_KMODS` (only optional file systems selected it) |
| IPTV (2026-11-06): `igmpproxy`, `udpxy`, `luci-app-udpxy`, `luci-i18n-udpxy-ru`; kernel: multicast routing for IPv4 and IPv6 | multicast IPTV of the ISP behind the router and udpxy for players; a set-top box on its own VLAN, IPTV apps and multicast inside the LAN stay ([section 8](#8-routing-acceleration-and-iptv)) |
| ~~Kernel: bridge VLAN filtering, xattr~~ | **kept (2026-11-01, against the approved list).** Bridge VLAN filtering: netifd always sets `IFLA_BR_VLAN_FILTERING` (0 or 1) when it creates a bridge (`system-linux.c`), and a kernel without the option answers `EOPNOTSUPP` (`br_vlan_filter_toggle()` stub): on the QEMU bench `br-lan` never came up and the LAN had no address. xattr of jffs2 and tmpfs: overlayfs keeps the opaque directories of the overlay in `trusted.overlay.opaque`; without xattrs on the upper file system it warns `failed to set xattr on upper`, and creating a directory where one of the squashfs was deleted fails with EIO (`ovl_set_opaque_xerr()` in `fs/overlayfs/dir.c`). jffs2 is the overlay, tmpfs that of the first boot |

**Kept:** the hardening ([section 9](#9-kernel-hardening)), bridge VLAN filtering and the xattrs of jffs2 and tmpfs (above). **Not added:** zram ([section 11](#11-zram)).

**Added to the official set:** `luci-light` pages for the firewall, PPP and WireGuard with `luci-i18n-base-ru` and `luci-i18n-firewall-ru`; `kmod-wireguard` (a module since 2026-11-03, loaded with a tunnel), `wireguard-tools`, `luci-proto-wireguard` (with `resolveip`); since 2026-11-03 `kmod-amneziawg`, `amneziawg-tools`, `luci-proto-amneziawg` with Russian ([section 13](#13-vpn-wireguard-and-amneziawg)) and `https-dns-proxy`, `luci-app-https-dns-proxy` with Russian ([section 14](#14-encrypted-dns-doh)); `travelmate`, `luci-app-travelmate`, `luci-i18n-travelmate-ru`, `iwinfo`, `curl` (libcurl over mbedtls, without zlib, FTP and `file://`; with HTTP/2 and `libnghttp2` since 2026-11-03, for DoH, [section 14](#14-encrypted-dns-doh)); since 2026-11-13 WAN L2TP (`xl2tpd`, `ppp-mod-pppol2tp`, `kmod-pppol2tp`, `kmod-l2tp`; +64 KiB of the image, +61 KiB of `root.squashfs`, +2 KiB of kernel RAM, [section 13](#13-vpn-wireguard-and-amneziawg)), because some ISPs connect over L2TP and the image has no package manager (`luci-proto-ppp` and `kmod-udptunnel4/6` were already in the image); since 2026-11-17 `luci-app-fwupdate` and `luci-i18n-fwupdate-ru`, the firmware updates from LuCI (`root.squashfs` +11 KiB, [section 17](#17-firmware-updates-from-luci)); since 2026-11-19 `watchcat`, `luci-app-watchcat` and `luci-i18n-watchcat-ru`, a ping watchdog that the image could not get later without a package manager, off until a rule is added: the build ships an empty `/etc/config/watchcat` instead of the package's rule (a reboot after 6 h without a reply from 8.8.8.8). `root.squashfs` +7 KiB, the image unchanged; with a rule about 0.24 MB of RAM (the shell 156 kB private, `sleep` 40–44 kB, page tables and kernel stacks; QEMU bench), and nothing without one; `igmpproxy`, `udpxy`, `luci-app-udpxy`, `luci-i18n-udpxy-ru` until 2026-11-06 (IPTV, above). The packages step put them in on 2026-11-01 ([section 2](#2-size-of-the-programs)); `rpcd-mod-rrdns` stays (4 KiB, a dependency of `luci-light`).

**Decision (2026-11-01, with the later changes dated above):** the image leaves out what the tables list and adds what is listed above, each with the owner's approval of its cost. A change of either list needs that approval again ([AGENTS.md](AGENTS.md#rules)).

## 11. zram

The official image runs without swap: `KERNEL_SWAP` is off for `small_flash` targets (`config/Config-kernel.in`), so the official `zram-swap` would not even start on this router. zram costs the swap code of the kernel, zram, zsmalloc and a compressor, in flash and RAM, plus CPU. It only helps under memory pressure: without swap the kernel then drops the page cache of squashfs and decompresses it from flash again, which may be what made LuCI slow on 4pda.

**Measured (2026-11-03).** zram built in (`SWAP`, `ZRAM`, `ZSMALLOC`, lzo-rle) with `zram-swap`, `hybrid` profile: kernel 1854 instead of 1823 KiB in flash and 6194 instead of 6105 KiB in RAM, `root.squashfs` +7 KiB (the script, `kmod-lib-lzo`, the swap applets of busybox come back), the image 5697 instead of 5633 KiB (1919 KiB free). zram can only take anonymous memory, and all programs together had 3.6 MB of it on the router (`AnonPages`, `o2`); the page cache of squashfs and the slab of the kernel (conntrack among it) stay in RAM either way. In the peak test of [section 12](#12-tests-on-the-router) `MemAvailable` did not go below 11 MB.

**Decision (2026-11-01):** the first build goes without zram. 2026-11-03: still without, pending a decision: it would cost 64 KiB of image and ~100 KB of RAM for at most a few MB under pressure the router has not shown.

## 12. Tests on the router

The unit of the tests is at a remote site: ISP over DHCP behind CGNAT, reached over WireGuard through a VPS, nobody at the site unless noted. Images are flashed with the settings kept and measured the same way before and after. The tools are in `tests/router`; the debug series of the 5 GHz TX research is in `tests/mt76-debug` (`AGENTS.md`, Diagnostics).

**`hybrid` against `o2`** (2026-11-03): 2.4 GHz on channel 1 `HT20` (WPA2), 5 GHz on channel 52 `VHT80` (WPA3 only); night, two clients on 2.4 GHz. `router-bench.sh` and `luci-bench.sh`, the median of 3 runs of each program test; WireGuard with 20 MB through `nc` to a host behind the VPS.

| | `hybrid` | `o2` |
|---|---|---|
| `MemAvailable`, kB: program bench at 22 min / during the LuCI runs | 15 936 / 18 328–19 288 | 14 328–14 896 / 13 624–15 692 |
| Private memory: hostapd / wpa_supplicant / netifd / rpcd / dnsmasq / uhttpd / procd, kB | 576 / 428 / 628 / 648–692 / 224 / 164 / 220 | 568 / 440 / 616 / 624 / 232 / 224 / 208 |
| Idle CPU over 30 s | 97.8 % | 98.6 % |
| busybox: `ash` loop / exec / `gzip` 4.6 MB / `sha256sum` 3 × 4.6 MB, s | 1.33 / 1.09 / 8.34 / 4.23 | 1.05–1.10 / 1.09 / 6.37–6.51 / 1.71 |
| ucode: loop / JSON, s | 3.02 / 1.74 | 2.99 / 1.49–1.50 |
| `jsonfilter` / `ubus call` / `uci show` / `wg genkey \| pubkey` / `nslookup`, s | 2.05 / 1.83 / 1.70 / 1.92 / 1.34 | 1.92–1.93 / 1.82–1.83 / 1.66–1.68 / 1.38 / 1.35 |
| LuCI ubus batches: Overview / Wireless / Firewall, ms | 1146–1151 / 274–277 / 62–63 | 1131–1136 / 250–256 / 57–59 |
| Boot after sysupgrade, s: LAN bridge / WAN / 2.4 GHz / 5 GHz | 89.0 / 98 / 100.4 / 133.9 (ACS) | 78.1 / 86 / 87.1 / 97.6 |
| WireGuard through the VPS, router sends / receives (CPU busy) | 25.9–26.9 Mbit/s (65–73 %) / 19.4–23.2 (64–71 %) | 25.2–25.9 (70–71 %) / 18.8–22.5 (63–74 %) |
| Image / free for settings, KiB | 5633 / 1983 | 5889 / 1727 |

* `o2` is faster where busybox and the libraries work: the `ash` loop by 18–21 %, `gzip` by 22–24 %, `sha256sum` by 60 %, `wg genkey | pubkey` by 28 %, JSON in ucode by 14 %. ucode itself, `ubus`, `uci` and starting a program are the same: OpenWrt's own projects stay at `-Os` ([section 5](#5-compiler-and-flags)). LuCI is 1–9 % faster, the boot reaches the LAN 11 s earlier (init scripts run on busybox `ash`); WireGuard, forwarding and idle CPU are the same.
* Costs: 256 KiB of flash and 1–3.5 MB less `MemAvailable` (the larger code takes more page cache; the private memory of the daemons is the same).
* `luci getFeatures` takes 778 ms, two thirds of the Overview batch (27 starts of `hostapd -v…`, `wpa_supplicant -v…` and `dnsmasq --version`); the browser keeps the result for the session, so it costs the first page after login.
* WireGuard was limited by the path through the VPS, not the CPU.

**Decision (2026-11-03):** `o2`.

**Peak load** (`o2`, 2026-11-03): a 6 MB file in `/tmp` (a sysupgrade image), 2000 DNS lookups of unique names (3483 conntrack entries) and LuCI at once. `MemAvailable` 19.2 MB before, at least 11.2 MB during, 19.6 MB a few minutes after; the slab grew by 1.2 MB (about 350 bytes per conntrack entry). `vm.min_free_kbytes` is 8192 (OpenWrt's value for 64 MB), outside `MemAvailable`.

**After the IPv6, VPN and DoH step** (2026-11-03, 6337 KiB): programs and LuCI within 1–5 % of the image before; `MemAvailable` 2–3.5 MB higher, within the spread of one image between boots ([section 4](#4-ipv6)). `wireguard` loads with `chacha_mips` and `poly1305_mips` when netifd brings up `wg0`; `amneziawg` (77 824 bytes) loads with a test interface and unloads after it. DoH answered from the first lookup (70–80 ms through dnsmasq), no DNS went to the WAN.
* **Found: DoH over HTTP/1.1.** libcurl had no HTTP/2: every request logged an error, and a burst of 40 parallel lookups on 3 open connections got 7 answers in 11.7 s, the rest timed out. With HTTP/2 back in libcurl ([section 14](#14-encrypted-dns-doh)) each instance keeps one TLS connection, bursts of 40 got all answers in 1.3–1.9 s and a burst of 100 in 4.6 s, an instance takes 608–616 kB private.
* **IPv6 on the unit:** the settings of a fresh install added by hand (under a guard that would have restored them). The LAN got its ULA and fw4 its IPv6 rules; the ISP offers no IPv6 on this line (solicitations without an answer), so `wan6` stays pending, as on the official image. `/proc/net/snmp6` counters stay at 0 on this kernel; nft counters show IPv6 traffic. IPv6 from an ISP that offers it remains untested on the router.

**Boot time** (2026-11-03, 15 reboots of the image with HTTP/2, some with a profiler started at `S01`):

| Boots | odhcpd | WAN up, s | 2.4 / 5 GHz AP, s | Wi-Fi setup restarted |
|---|---|---|---|---|
| 8 | enabled | 86–117, median ~100 | 106–185 / 118–194 | 7 of 8 |
| 4 | disabled | 79–91, median ~84 | 86–143 / 92–155 | 0 of 4 |
| `o2` before the step (one first boot) | — | 86 | 87.1 / 97.6 | — |

* **The boot is bound by reading the flash.** The CPU spent 76–90 % in the kernel; the Wi-Fi setup sat in state D in `execve`, `mmap2` and `read`. The GD25Q64 is driven at 10 MHz (most MT7628 boards of the tree use 40–50 MHz), without DMA, and `root.squashfs` has blocks of 1024 KiB: a page not in the cache costs the read and the xz decompression of a whole block. By 205–213 s the kernel had read 46 MiB of the 5.5 MiB rootfs with odhcpd disabled and 77 MiB with it, while `MemAvailable` stayed above 12.4 MB.
* **odhcpd adds about 30 MiB of reads** while netifd sets up the radios. netifd gives each radio's setup script 30 s (`DEFAULT_SCRIPT_TIMEOUT`); a script that runs out of time is killed and the radio set up again, 30–80 s later.
* hostapd waits 0–47 s per boot in `COUNTRY_UPDATE`, with or without odhcpd: the rest of the spread.
* **Found: DNS in the clear after each boot.** The stop of https-dns-proxy at shutdown restored the servers of dnsmasq, so after the next boot dnsmasq asked the ISP's DNS until the proxies ran (fixed by feed patch `0005`, [section 14](#14-encrypted-dns-doh)).

**Wi-Fi on 2.4 GHz** (2026-11-03, evening; a PC with a one-stream 802.11n USB adapter at −57…−64 dBm, a download of many TCP flows, 20 s per run):

| | `HT20` (3 runs) | `HT40` with `noscan` (2 runs) |
|---|---|---|
| To the PC, Mbit/s | 20.5 / 29.5 / 24.6 | 24.0 / 21.8 |
| Rate router → PC | MCS 4–6, 39–65 Mbit/s | MCS 2–3 at 40 MHz, 45–60 Mbit/s |
| Retries per packet / failed per 20 s | 0.36–0.54 / 13–64 | 0.72–0.76 / 354–746 |
| Channel busy / of it the router's TX | 88–90 % / 79–83 % | 89 % / 86 % |
| CPU idle | 43–57 % | 59 % |

* The channel is the limit, not the CPU. `HT40` alone stays at 20 MHz (hostapd's coexistence scan finds overlapping networks); with `noscan` the router's rate to the PC falls and the losses grow tenfold, for no gain, while the wider channel takes the air of the neighbours on channels 2–8.
* **Found: mt7603 hung once** when the radio was switched `HT20` → `HT40` under that load (an unanswered `MCU_EXT_CMD_CHANNEL_SWITCH`, hostapd in state D until a reboot). The same switch without load and the switch back under load passed; on the debug image 27 switches, 12 of them under UDP load, and one under a TCP download passed later (2026-11-05/06).

**Decision (2026-11-03):** 2.4 GHz stays at `HT20`. For more speed the client goes to 5 GHz or gets a better signal.

**A phone on 5 GHz and 2.4 GHz** (the same evening, speed tests of the phone):

| Phone | Signal at the router | Rates (router → phone / back) | Speed test | CPU idle |
|---|---|---|---|---|
| 5 GHz, next to the router | −31…−43 dBm | VHT MCS 8–9, 2 streams / the same | 45–67 Mbit/s | 13–26 % |
| 5 GHz, a far room | −70…−81 dBm | VHT MCS 4–9 / MCS 0–5 | 60–66 Mbit/s | 8–20 % |
| 2.4 GHz, next to the router | −28 dBm | HT MCS 12 / MCS 13 | 8–10 Mbit/s | 75–80 % |

* 5 GHz between Wi-Fi and the internet is bound by the CPU at 65–75 Mbit/s, about 1.5 % CPU per Mbit/s.
* The slow 2.4 GHz to the phone came with many retries to a device in power save. Later tests found the cause in the phone, not the router: it streams audio to Bluetooth headphones, which share its 2.4 GHz radio, so the router's frames to it are lost while its own uploads go through; at night, asleep, the phone downloaded 26–51 Mbit/s on 2.4 GHz, and UDP to an IoT client reached 45 Mbit/s at 0.07 retries per packet.

**The debug image** (`build.sh --dev`, 2026-11-05): `MemAvailable` 11–14 MB (18–19 MB on the release image). With `perf` unpacked in `/tmp` (6 MB) it fell to about 5 MB, and a UDP test spent 33 % of the CPU in `__udelay` of the SPI driver and 30 % in the LZMA decoder: the page cache dropped the programs and read 177 MiB of the 5.5 MiB rootfs in 25 minutes. Without `perf` the test read nothing from the flash. Memory pressure turns into flash reads at run time as at boot, so the flash clock bounds both. The own sensitivity fix of mt7603 (`0322`) moved the threshold between −100 and −94 dBm on a quiet channel and between −100 and −82 dBm on a busy one (false CCA up to 2426 per interval), near the weakest client's RSSI − 15 dB; without the fix it never moved. 16.5 hours without a hung task, soft lockup, MCU timeout or flash error; `MemAvailable` 14.1–14.9 MB.

**The clock of the SPI flash** (2026-11-05, the debug image with `test_speed_hz`, `spitest.sh`): everything but `rootfs_data` read at 9.67 MHz for reference, then at each clock, compared by SHA-256. `spi-mt7621` divides 193.3 MHz by a whole number of at least 2.

| Clock (divider) | Reads equal to the reference | Read rate (with `sha256sum`) |
|---|---|---|
| 9.67 MHz (20), the device tree's | — | 0.85 MB/s |
| 21.5 MHz (9) | 3 of 3 | 1.42 MB/s |
| 32.2 MHz (6) | 3 of 3 | 1.79 MB/s |
| 38.7 MHz (5) | 3 of 3 | 1.91 MB/s |
| 48.3 MHz (4) | 3 of 3 | 2.05 MB/s |
| 64.4 MHz (3) | 5 of 5 | 2.22 MB/s |
| 96.7 MHz (2) | 0 of 1 | 2.43 MB/s |

* Writes at 64.4 MHz read back the same at 9.67 MHz. Raw reads of `rootfs` take 4.76 MB/s at 64.4 MHz and 4.05 MB/s at 48.3 MHz.
* 96.7 MHz fails with Fast Read too (`m25p,fast-read`, 2026-11-06), although the chip allows it up to 120 MHz: the controller works only in SPI mode 0 and samples half a period after the flash drives a bit, 5.17 ns at 96.7 MHz and 7.76 ns at 64.4 MHz against the 7 ns (`tCLQV`) the GD25Q64 needs. Fast Read gains nothing at 64.4 MHz; the driver's time goes to waiting for the transfer (71 % of its samples).
* Other units of the v4 carry Winbond, XMC or cFeon chips ([section 15](#15-the-4pda-thread)), whose plain reads are allowed up to 50 MHz. `tCLQV` within 7.76 ns: W25Q64JV 6 ns, W25Q64FV 7 ns, XM25QH64C 7 ns, GD25Q64 7 ns, cFeon EN25QH64A 8 ns at 30 pF (6 ns at 15 pF). At 48.3 MHz half a period is 10.35 ns, within every chip.

**Decision (2026-11-06): every chip gets the chance of 64.4 MHz by a check at boot, and falls back to 48.3 MHz.** The device tree sets 48.3 MHz (`spi-max-frequency` 50 MHz) and `openwrt,fast-frequencies = <65000000>`; patch 951 reads the first 128 KiB at 48.3 MHz and twice at 64.4 MHz before the partitions are registered and keeps 64.4 MHz only if all three are equal; `dmesg` logs the chip and its clock, so reports from other units show which chips pass. The risk taken: a chip that passes at boot may have less margin when hot, most of all the cFeon. Cost: 1 KiB of kernel, about 100 ms at boot. Not used: a check from userspace (the kernel's first reads would run before it) and Fast Read. Checked on the router with a device tree that tries 96.7 MHz first: that read differed, 64.4 MHz passed, and every partition but `rootfs_data` read the same at 48.3 MHz as at the clock chosen.

**The boot at 64.4 MHz** (the debug image, the first boot after a sysupgrade, one each; s after the kernel started):

| | 9.67 MHz | 64.4 MHz |
|---|---|---|
| preinit / procd init / modules loaded | 10.7 / 32.3 / 40.8 | 7.9 / 24.8 / 30.5 |
| LAN bridge forwarding | 78.5 | 58.3 |
| WAN up / wg0 up | 154 / 164 | 85 / 85 |
| 2.4 GHz / 5 GHz access point | 239 / 336 | 139 / 194 |

**GRO, flow offloading and threaded NAPI with iperf3** (2026-11-05/06, the debug image at 64.4 MHz). An iperf3 server on the internet and, later, on a PC at the site; a PC on the cable and a phone on 5 GHz (−46 dBm, VHT MCS 9, 2 streams), 4 TCP streams for 20 s in a 240 s cycle, one state of the router per cycle (`labtest.sh`, `kprof`), each state 3 times. CPU busy per Mbit/s, mean of the runs:

| Run | A: GRO with fraglist (default) | B: GRO without fraglist | C: no GRO | D: A without flow offloading |
|---|---|---|---|---|
| PC cable, download | 75 Mbit/s, 0.74 %/Mbit | 72–84, 0.72 | 64–78, 0.67 | 68–70, 1.34 |
| PC cable, upload (port limit) | 0.59 | 0.73 | 0.49 | 1.02 (busy 100 %) |
| Phone, upload (Wi-Fi → WAN) | 85–93 Mbit/s at 99–100 % busy, 1.11 | 79–87, 1.18 | 84–90 at 91–96 %, 1.06 | 69–73 at 100 %, 1.41 |

* Flow offloading is worth its place: without it the same traffic costs 1.3–1.8 times the CPU.
* No GRO is the cheapest, 5–17 % less CPU per Mbit/s: neither Wi-Fi nor `eth0` computes checksums in hardware, so a merged packet is checksummed again when it is split (`csum_partial` left the top of the profile). GRO without fraglist is the worst.
* The phone's downloads through the internet (12–20 Mbit/s) were limited before the router: the ISP's 100 Mbit/s policer drops the bursts of a 1 Gbit/s sender. With the server pacing each flow at 24 Mbit/s the PC downloaded 92–93 Mbit/s with 0–5 retransmissions, against 50–81 Mbit/s with 187–495 unpaced.

With the server on the PC at the site (A, C, T: A with threaded NAPI on `eth0`, U: no GRO with threaded NAPI; how late a 100 ms timer of a normal process ran):

| Run | A | C | T | U |
|---|---|---|---|---|
| Phone ← PC (LAN → 5 GHz) | 88–91 Mbit/s, 1.04 %/Mbit, late 0.96–1.26 s | 93, 1.02, late 8.8–9.9 s | 91–93, 1.01, late 0–1 ms | 91–95, 1.01, late 0–1 ms |
| Phone → PC (5 GHz → LAN) | 77–81, 1.19 | 82–85, 1.11 | 76–83, 1.17 | 87–90, 1.05 |
| PC cable download (paced) | 0.70 | 0.61 | 0.75 | 0.67 |

* The router reaches about 90 Mbit/s to a phone on 5 GHz with the CPU 91–96 % busy.
* Without threaded NAPI such a download starves every process for 1–10 s: the receive path of `eth0` runs in softirq. In a kernel thread the scheduler shares the CPU at the same rate and cost.
* U is the best state: the phone's upload 10 % faster at 10 % less CPU per Mbit/s, the cable download 14 % cheaper, nobody starved.
* In the phone's download mt76 waits for reads of MT7612E registers over PCIe: the TX cleanup takes about 15 % of the CPU (the 5 GHz TX path below).

Two checks before GRO went off (2026-11-06, night):
* **WireGuard is faster in U, both ways** (iperf3 of the router through its tunnel to a host behind the VPS, 85 ms round trip, paced at 40 Mbit/s): upload 27.7 Mbit/s in A and 29.8 in U with more CPU left; download 23.1 and 24.7 Mbit/s. GRO on `wg0` itself changes nothing (31.2 against 31.6 Mbit/s up, 27.0 against 27.05 down, the release image).
* **netifd's `gro` option reaches every interface, Wi-Fi included**, and Wi-Fi interfaces created anew come back with GRO on.

**Decision (2026-11-06): GRO off and threaded NAPI on `eth0` by default** (the owner, with what GRO off costs: nothing measured, against the defaults of OpenWrt, IPTV, PPPoE on the router and a long run not yet measured in U).
* GRO is off in the kernel: `register_netdevice()` turns on GSO for a new device but not GRO (patch 601), so every interface starts without it: `eth0`, every Wi-Fi interface (access points, a guest network, the client of travelmate) and the tunnels. A device section with `option gro '1'` turns it on, with fraglist. The first version set `gro '0'` in device sections and missed every interface with another name; a hotplug script would have needed `ethtool` (about 100 KiB).
* Not `/etc/board.json`: jshn turns `-` in a key into `_` (`phy0-ap0` → `phy0_ap0`), and OpenWrt's helper writes `"gro": "0"` as a string, which netifd ignores.
* `/etc/init.d/a5v4-threaded-napi` writes 1 to `/sys/class/net/eth0/threaded` at every boot (`START=11`). A hotplug script passed the QEMU bench and did nothing on the router: the built-in Ethernet driver creates `eth0` before procd starts, and procd's coldplug announces only devices with a device node; on malta `eth0` is a module and gets its event.
* Cost: none measurable; the kernel has the same size.

**Interrupt moderation** (2026-11-06/07, the debug image; PC on the cable against the internet, paced; phone on 5 GHz against the PC; states N: none, E: delay interrupt of `eth0` at 200 µs or 16 frames received and 200 µs or 32 sent, W: E and `delay_int` of the MT7612E):

| PC on the cable | N (6 runs) | E and W (12 runs) |
|---|---|---|
| Download, 83–89 Mbit/s | 0.67 % CPU per Mbit/s, idle 41 %, 19 000 interrupts of `eth0`/s | 0.54, idle 53 %, 6 100 |
| Upload, 87–92 Mbit/s | 0.58, idle 48 %, 8 400 | 0.46, idle 58 %, 4 900 |

| Phone on 5 GHz | `delay_int` 0 (E) | `delay_int` 0x9032880a (W) |
|---|---|---|
| UDP from the router, CPU-bound | 19.7 Mbit/s, 4.96 %/Mbit, 3 200 interrupts of the MT7612E/s | 19.8, 4.87, 2 200 |
| LAN → 5 GHz | 91.7 Mbit/s, 1.01 %, 4 800 | 91.9, 1.01, 2 800 |
| 5 GHz → LAN | 87.4 Mbit/s, 1.05 %, 2 600 | 85.8, 1.08, 1 600 |

* The delay interrupt of `eth0` saves a fifth of the CPU per Mbit/s on the cable at the same throughput, with a third of the interrupts; its cost is the delay, 3.22 ms instead of 3.03 ms of ping to the ISP's gateway at idle. At the packet rate of WireGuard (about 2300/s) it changes nothing: the tunnel is bound by its crypto.
* The delay interrupts of the MT7612E cut its interrupts by a third to two fifths at the same throughput and CPU: its CPU goes to the TX cleanup, not to the interrupts.
* `0323`–`0325` on the router: RSSI from RCPI (`0325`) read a client 1–3 dB lower than IBRssi an hour before; the deadlock fix (`0323`, since 2026-11-29 the upstream `0342`) and the EDCA change (`0324`) have nothing to show without the failure they fix.

**Decision (2026-11-07): both delay interrupts on by default** (the owner). `eth0` at 200 µs or 16 frames received and 200 µs or 32 sent (`FE_DLY_INT_DEFAULT`): a fifth less CPU per Mbit/s on the cable for 0.2 ms of latency. The MT7612E at `delay_int` 0x9032880a (TX after 16 frames or 1 ms, RX after 8 frames or 200 µs; `options mt76x02-lib delay_int=0` in `/etc/modules.conf` turns it off): no gain and no harm measured; kept to watch in use, where a mix of loads could gain from fewer interrupts. Its costs to watch: up to 0.2 ms more latency on 5 GHz with sparse traffic, TX completions up to 1 ms later for AQL, and a mode of mt76 nobody else runs. The mt7603 gets the same (`0327`); the status bits of its delay interrupts, in no header, were found on the router (bit 22 RX, bit 23 TX). On the release image: 500 pings of 1400 bytes to a 2.4 GHz client without a loss, `MemAvailable` 19.4 MB two minutes after boot.

openwrt/mt76#1138 (2026-11-29), which fixes mt76 on hosts without MSI as here, was tested as it is: the TX delay interrupt stays pending without it, as the pull request says, but did not hold the line here, and with it the interrupt rates and losses were the same. The build takes nothing of it: `0326` already acks the raw status ([test report](https://github.com/openwrt/mt76/pull/1138#issuecomment-7254393312)).

The delay interrupt of `eth0` on OpenWrt main (2026-11-28, Linux 6.18, a PC on the cable against the internet, paced; off and on alternating, 12 cycles):

| | delay off | delay on |
|---|---|---|
| Interrupts of `eth0`/s, download / upload | ≈21 000 / ≈11 000 | ≈7 100 / ≈5 300 |
| CPU busy, download at ≈92 Mbit/s | 59–65 % | 48–51 % |
| CPU per Mbit/s, download / upload | ≈0.67 / ≈0.56 | ≈0.53 / ≈0.50 (upload within the spread) |
| Ping to the ISP's gateway at idle | 3.2 ms | 3.4 ms |

Submitted as [openwrt/openwrt#26995](https://github.com/openwrt/openwrt/pull/26995) (2026-11-28). Since its update of 2026-11-29, after a review comment about the 180 boards it would change, the delay is off by default on every SoC: a board opts in with four `mediatek,*-delay-*` properties of the Ethernet node, and a second commit sets them for the Archer C50 v4 alone.

**The 5 GHz TX path of `mt76x02`** (`0328`–`0331`, 2026-11-07…12, a debug image with runtime switches and read counters). A register read of the MT7612E over PCIe costs 1.35 µs, a descriptor word in RAM 0.10 µs. Under UDP from the router about 12 % of the CPU went to such reads: index reads of empty TX queues 6.1 %, the TX status FIFO 4.4 % (3.6 % of it empty polls), the rest under 1.5 %. 93–95 % of the cleanup calls found an empty queue, and there was one TX status per frame. A/B sessions at the site, 3 pairs of alternating 4-minute cycles each, a result counted only when it is better in every pair (the spread rule):

| Session | Change | Result |
|---|---|---|
| T2: `0328` (skip the cleanup of an idle queue) + `0329` (no index re-read) | about 40 000 PCIe reads/s less in a TCP download | UDP to the phone 21.7 → 23.1 Mbit/s (+6.5 %); TCP download (port-capped at ~90 Mbit/s) 1.7 points more idle; upload within the spread |
| T4: `0330` (no status poll at completion for frames without a status request) + `0331` (none at TX NAPI entry) | about 18 450 PCIe reads/s less | UDP 21.3 → 22.2 Mbit/s (+4 %); TCP within the spread; one valid status per frame, no timeout, rate control unchanged |
| All four, with 20 Mbit/s of UDP on 2.4 GHz at once | — | UDP to the 5 GHz phone 21.9 → 24.1 Mbit/s (+10 %); the 2.4 GHz load during a 5 GHz download 8.0 → 8.5 Mbit/s (+6 %); 5 GHz upload ping −1.8 ms |
| T3: `0332` (descriptor write-back walk) | break-even at about 13 frames per cleanup | no difference within the spread; dropped |

* At partial load the saved CPU shows as a little more idle; at CPU saturation (UDP from the router, or the second radio busy) it becomes throughput.
* **24 hours in daily use** with all four on: no reboot, TX hang, mt7603 reset or kernel warning; status FIFO polls −41 %; status timeouts 0.082 % against 0.093 % without the patches, clustered in bursts to the sleeping phone (power-save delivery under load); three full WPA3 logins (the phone logs in again every 12 hours, the lifetime of the PMK). 8 channel switches 52 → 36 → 52 under load took 1.83–2.02 s with and without the patches alike.
* Losses before the driver in some continuous UDP runs to a phone at −81 dBm (thousands of datagrams, in both states) were not explained; the traced runs placed such losses in mac80211's power-save buffer.
* DFS was not tested: under the first-boot country `PA` channel 52 has no DFS flag.
* `0330` v2 (2026-12-07): the skip depends on the packet ID alone; the first version also read a flag of the skb without the lock that guards it, and that check never skipped a poll here, so the numbers of T4 hold.

**Decision (2026-11-11, the owner):** `0328`–`0331` on by default behind the parameter `tx_opt` of `mt76x02_lib` (`15`; `0` at `/sys/module/mt76x02_lib/parameters/tx_opt` turns all four off, `options mt76x02-lib tx_opt=0` in `/etc/modules.conf` keeps it off); `0332` and the debug counters are left out. The release image with them (2026-11-13): no warning, `MemAvailable` 18.5–20.2 MB, switching `tx_opt` at run time left nothing in `dmesg`.

**A/B of the mt7603 sensitivity fix `0322`** (2026-11-28, night; a debug image that switched the fix at run time; channel 1, HT20; 7-minute windows A B B A; pings to the two 2.4 GHz clients and 0.5 Mbit/s of UDP to the weaker one, an 802.11g client at −62 dBm):

| Pair (A/B) | Threshold active in A | Busy, A/B | CCK false CCA per 5 s, A/B | Retries to the weaker client, A/B |
|---|---|---|---|---|
| 01/02 | 83/84 | 8.29 / 13.03 % | 326 / 668 | 0.601 / 0.444 % |
| 04/03 | 84/84 | 8.45 / 13.29 % | 311 / 709 | 0.675 / 0.533 % |
| 05/06 | 84/84 | 8.24 / 13.30 % | 321 / 727 | 1.159 / 0.907 % |
| 09/10 | 0/84 | 2.37 / 2.29 % | 236 / 258 | 0.918 / 0.707 % |
| 12/11 | 1/84 | 2.35 / 2.37 % | 310 / 308 | 0.918 / 1.020 % |

* While the threshold worked (the neighbours' networks on), the channel was busy a third less and CCK false CCA halved; the threshold stayed between −100 and −92 dBm, below the weakest client's RSSI − 15 dB.
* The cost: 0.14–0.25 points more retries to the weaker client, about the spread between windows of the same code; no failed frame, no lost ping. On the quiet channel after a mains cut in the area the threshold stayed at 0, as designed.
* v2 (2026-12-07), after Chen Minqiang's version: the threshold is capped at `sensitivity_limit`, and a margin below −100 dBm selects the default gain. A simulation over limits 0–60 and RSSI −127…−20 dBm gives v1 and v2 the same thresholds with the default limit while the weakest station is at −113 dBm or above (RSSI from RCPI stays above −110 dBm), so the A/B holds for v2; v1 could go above a small or odd limit and wrapped below −113 dBm.

**Decision (2026-11-28, the owner):** submit `0322` with both sides of the result ([openwrt/mt76#1198](https://github.com/openwrt/mt76/pull/1198)); v2 follows the review.

**Decision (summary of this section):** programs at `o2` (2026-11-03); 2.4 GHz at `HT20` (2026-11-03); the flash at 48.3 MHz with a boot check for 64.4 MHz (2026-11-06); GRO off and threaded NAPI on `eth0` (2026-11-06); both delay interrupts on (2026-11-07); `0328`–`0331` on behind `tx_opt` (2026-11-11); `0322` submitted (2026-11-28).

## 13. VPN: WireGuard and AmneziaWG

**Modules, loaded with a tunnel.** Built in, WireGuard took kernel RAM on every router, also on those without a tunnel. AmneziaWG is built outside the kernel tree and can only be a module. Both are modules now and take RAM only while a tunnel exists:

* **WireGuard:** `kmod-wireguard` loses its `AUTOLOAD` (`package/kernel/linux/modules/netsupport.mk`). netifd creates the interface with `ip link add … type wireguard`, the kernel asks for `rtnl-link-wireguard`, and OpenWrt's `modprobe` loads the module. The ChaCha20 and Poly1305 of MIPS come with `kmod-crypto-lib-chacha20` and `-poly1305` (`chacha-mips.ko`, `poly1305-mips.ko`) instead of being built in.
* **AmneziaWG:** its protocol handler (`amneziawg.sh`) runs `modprobe amneziawg` itself.
* **L2TP (2026-11-13):** `kmod-l2tp` and `kmod-pppol2tp` lose their `AUTOLOAD` (`netsupport.mk`), and `feeds-patches/packages/0003` makes `boot()` in `xl2tpd.init` a no-op so neither `xl2tpd` nor the kernel modules consume RAM on routers without an L2TP interface. When an L2TP WAN comes up, `/lib/netifd/proto/l2tp.sh` starts `xl2tpd` itself; when `xl2tpd` opens a `PPPoL2TP` socket, the kernel asks for `net-pf-24-proto-1` (`MODALIAS` of `l2tp_ppp`) and `modprobe` loads `l2tp_ppp` and `l2tp_core`. An LNS server that wants `xl2tpd` running from boot needs `/etc/init.d/xl2tpd start` in `/etc/rc.local`. `xl2tpd` 1.3.18 is built with `-std=gnu17` (`0002`) under GCC 15.
* **The UDP tunnel code** they share (`NET_UDP_TUNNEL`, `kmod-udptunnel4/6`) stays built in.

**AmneziaWG** comes from the feed [awg-openwrt](https://github.com/Slava-Shchipunov/awg-openwrt), pinned in `feeds.conf.default` to `03b62269e2` (AmneziaWG 3.1):

* the packages are `kmod-amneziawg` 3.1.20260906, `amneziawg-tools` 3.1.20260812 (`awg`, the netifd protocol `amneziawg`) and `luci-proto-amneziawg` with a Russian translation;
* without the obfuscation options (`awg_jc` … `awg_i5`) AmneziaWG speaks plain WireGuard;
* WireGuard stays too: it is upstream's, with its own LuCI page and `wg`. AmneziaWG is for those whose ISP blocks WireGuard by DPI.

**Kernel symbols.** AmneziaWG and mac80211 with IPv6 needed 67 symbols that `TRIM_UNUSED_KSYMS` had dropped (`in4_pton`, `in6_pton`, `ip6_dst_lookup_flow`, `strsep`, `kstrtoint` … for AmneziaWG; `register_inet6addr_notifier` and its unregister counterpart for mac80211), and modpost stopped the build on them. A module built outside the tree that misses a symbol stopped the build before `kernel-symbols.txt` was written, so the whitelist could not be regenerated the usual way. `build.sh` therefore makes modpost only warn (`KBUILD_MODPOST_WARN=1`); its own check then lists what is missing. The whitelist is the union of both builds again: 506 symbols, 445 for the router and 489 for QEMU.

**Cost** (packages as `.apk`, KiB):

| What | Packages | Size |
|---|---|---|
| AmneziaWG | `amneziawg-tools` 43, `kmod-amneziawg` 44, `luci-proto-amneziawg` 29, Russian 4 | 120 |
| WireGuard as a module | `kmod-wireguard` 37, the crypto libraries 17, in `root.squashfs` instead of the kernel | 54 |
| WAN L2TP | `xl2tpd` 48, `kmod-l2tp` 16, `kmod-pppol2tp` 9, `ppp-mod-pppol2tp` 5 | 78 |

In the image (against the same build without L2TP), WAN L2TP costs +64 KiB (+61 KiB of `root.squashfs`, Free 1279 → 1215 KiB) and +2 KiB of kernel RAM.

**Measured (2026-11-03, QEMU bench):**

* both modules are not loaded after the boot and are loaded with the tunnel;
* AmneziaWG without obfuscation completes a handshake with a WireGuard peer, and SSH works through it;
* two AmneziaWG interfaces with obfuscation (`jc 4`, `jmin 8`, `jmax 80`, `s1 15`, `s2 30`, `h1`–`h4`) complete a handshake *(bench)*.

**Measured for L2TP (2026-11-13, QEMU bench, 64 MiB):**

* at boot and before an L2TP interface is configured, no `xl2tpd` process runs and `l2tp_ppp`/`l2tp_core` are not loaded (`MemAvailable` 15 828 KiB at L2TP idle);
* when an L2TP WAN interface (`proto=l2tp`) connects to the bench LNS (`192.0.2.1`), `l2tp_ppp` and `l2tp_core` load automatically, `xl2tpd` logs `Using l2tp kernel support.` and pings pass to `10.65.0.1` over `l2tp-l2tp`;
* `xl2tpd` takes 108/960 KiB (`RssAnon`/`VmRSS`) and `MemAvailable` drops 15 828 → 14 616 KiB (−1 212 KiB including `xl2tpd`, `pppd` and modules); after `ifdown l2tp` the `10.65.0.x` address leaves *(bench)*;
* across a reboot with L2TP saved in `/etc/config/network`, `l2tp.sh` starts `xl2tpd` on demand during boot (`S60xl2tpd boot()` is a no-op), `l2tp_ppp`/`l2tp_core` load, `xl2tpd` logs `Using l2tp kernel support.`, and `10.65.0.x` answers ping 1 s after SSH *(bench)*.

Throughput on the router is still to be measured.

**Decision (2026-11-03; L2TP 2026-11-13):** WireGuard, AmneziaWG and WAN L2TP, all with modules (and `xl2tpd`) loaded on demand with a tunnel.

## 14. Encrypted DNS (DoH)

**Setup.** `https-dns-proxy` 2026.05.06 with `luci-app-https-dns-proxy` (Russian), configured as in openwrt-ax3200 (first-boot defaults, marker `a5v4.defaults.doh`):

* two instances, Cloudflare (`127.0.0.1#5053`) and Google (`#5054`), as the package ships them;
* `dnsmasq_config_update '*'`: dnsmasq asks only them (the service sets `noresolv`);
* `force_dns '0'`: clients are not forced onto the router's DNS. `force_dns` would also reject DNS over TLS (port 853), which breaks the Private DNS of Android;
* `conn_loss_time '30'`;
* libcurl with HTTP/2 (`libnghttp2`), since the router test ([section 12](#12-tests-on-the-router)): https-dns-proxy asks for HTTP/2 by default and sends the requests of an instance over one TLS connection, as parallel streams. Without it every request logged an error, and parallel requests needed a TLS connection each.


**Cost:**

* flash: `https-dns-proxy` 34, `libcares` 101, `libev` 26, the LuCI app 12, Russian 4: 177 KiB as `.apk`. libcurl and `ca-bundle` were already there for travelmate;
* RAM: 144 kB private and about 2.3 MB resident per instance, two instances *(bench)*;
* HTTP/2 of libcurl: `root.squashfs` 4370 → 4431 KiB, the image 6337 → 6401 KiB (1215 KiB free); `libnghttp2` is 72 KiB as `.apk`, and libcurl grows by 16 KiB. An instance then takes 160 kB private and about 2.5 MB resident *(bench)*.

**When DoH does not answer** (the DoH servers blocked or unreachable), no name resolves: dnsmasq asks only the proxies, and https-dns-proxy answers nothing when its request fails (`doh_response_cb()`). NTP cannot resolve its servers either. On the bench, which has no internet, the DNS and NTP checks failed this way. A fallback to the ISP's servers was built and measured: an option of the init script that keeps the resolv file and sets dnsmasq's `strict-order` instead of `noresolv`. In strict order a client retry moves the query one server down the list (`forward.c`), and dnsmasq's own `fast-dns-retry` resends to the same server. So with two instances the ISP's server answers only the third try. Linux (glibc), Android, the router's musl and busybox `nslookup` make two: with DoH down they still got no answer. With one instance the ISP answers the first retry. **Decision (2026-11-03): as in openwrt-ax3200, two instances and no fallback.** The fallback is not in the build.

**Found: proxy addresses left in dnsmasq** (feed patch `feeds-patches/packages/0001-*`, also in upstream master):

* the service backs up the server list of dnsmasq once, as a single empty entry when dnsmasq has none (the default);
* the service starts more than once after a boot, and every later start took that entry for a missing backup and backed up the proxy addresses into it (`doh_backup_server '' '127.0.0.1#5053' '127.0.0.1#5054'` on the bench);
* stopping or disabling DoH then put the proxy addresses back into dnsmasq, and an instance deleted in LuCI kept its address there.

The fix tests that the backup exists, as the restore does. A new test of the package covers it: it fails without the fix, and all 132 tests pass with it.

**Found: the DNS of the ISP after a reboot** (openwrt-ax3200, 2026-12-07; feed patch `0005`): on a reboot the init script ran its usual stop, which restored and committed the dnsmasq settings from before DoH, so after the boot dnsmasq sent every query to the ISP's DNS from the moment the WAN came up until the proxies ran: about 9 s on their router (Redmi AX6S, 25.12.6), the same package and the same settings as here. A power cut or a sysupgrade kept the DoH settings. The patch defines `shutdown()`: an enabled service leaves the dnsmasq settings alone, a disabled one is stopped and restored as before. With it their dnsmasq used only the proxies from its first start, and they answered 8 s after the WAN came up. Here it is checked by the package's tests (135 pass with the three new ones, 132 without the patch); on the router it is to be checked after r4. Submitted by openwrt-ax3200 as [mossdef-org/https-dns-proxy#16](https://github.com/mossdef-org/https-dns-proxy/pull/16).

**Turning DoH off** (for the README): LuCI → Services → HTTPS DNS Proxy, “Stop” and “Disable”, or `/etc/init.d/https-dns-proxy stop; /etc/init.d/https-dns-proxy disable`. dnsmasq then asks the ISP's DNS again, with no proxy address left. The bench checks this before its DNS and NTP checks *(bench)*.

**On the router** (2026-11-03, [section 12](#12-tests-on-the-router)): DoH answers, and the router sends no DNS in the clear. With HTTP/2 a burst of 40 lookups of unique names takes 1.3–1.9 s over the two connections of the proxies; over HTTP/1.1 the first burst got 7 answers in 11.7 s.

**The clock at a boot with DNS through DoH** (measured on the bench with `--internet`, 2026-12-10; [Method and sources](#method-and-sources)). https-dns-proxy verifies the TLS certificates of its servers (libcurl with the system CA bundle): with a clock past a certificate, the router's own curl, on the same library, fails with `mbedTLS: The certificate validity has expired`. The image runs two instances, Cloudflare on `127.0.0.1#5053` and Google on `#5054`, and dnsmasq asks both, so DNS keeps working while **one** certificate is valid at the router's clock. On 2026-12-10 the dates were: `cloudflare-dns.com` 2025-12-31 19:20 → 2026-12-21 19:20 UTC, `dns.google` 2026-11-03 08:29 → 2027-01-26 08:29 UTC.

A case on the bench: `sysntpd` and `https-dns-proxy` stopped, the clock set, https-dns-proxy started, then `sysntpd`, as procd starts them at a boot; polled for up to 5 minutes for a name nobody had asked before (NXDOMAIN is an answer, SERVFAIL is not) and for the clock within 2 s of the host's *(bench)*:

| Case | Clock set | Names again | Clock right | How |
|---|---|---|---|---|
| A: 28 days back | 2026-11-12, both certificates valid | 0 s | 4 s | recovered; three `--internet` runs: 0/4, 0/4, 0/4 s |
| B: 1 day before `dns.google`'s notBefore | 2026-11-02, Cloudflare valid | 1 s | 2 s | recovered through the Cloudflare instance |
| C: 1 day after `cloudflare-dns.com`'s notAfter | 2026-12-22, Google valid | 1 s | 4 s | recovered through the Google instance |
| D: 1 day before the earlier notBefore | 2025-12-30, both invalid | never (300 s) | never (300 s) | every name SERVFAIL, NTP cannot resolve its servers, the clock stays wrong |

Both instances fail only before the **earlier** notBefore (D) or after the **later** notAfter (2027-01-26 when this was measured, a clock about seven weeks ahead); between those dates one of them answers (B, C).

**The clock at a cold boot** (one run): QEMU malta with `-rtc base=2026-11-01`; the kernel logs `rtc_cmos 70.rtc: setting system clock to 2026-11-01T00:00:02 UTC`, but 43 s after the boot the guest reads 2026-12-10 10:47: OpenWrt's `sysfixtime` takes the later of the RTC and the newest file in `/etc` (the image's build time), and the file won. An old RTC changes nothing; a future one would. The router itself has no RTC hardware.

**The clock at a reboot of a running router** (bench, `--internet`, 2026-12-10). The bench's malta has an RTC the board lacks, and its platform reads it in `read_persistent_clock64()` (`arch/mips/mti-malta/malta-time.c`); `sysfixtime`'s `hwclock_save` would also write a corrected clock back on stop. The measurement therefore ran with the QEMU line temporarily changed to `-rtc base=2026-11-25` and with `initcall_blacklist=cmos_init`: the RTC driver never registered, `/dev/rtc0` did not exist, nothing wrote the CMOS, and each boot began with the pinned old date — so `sysfixtime`, the newest file in `/etc`, set the clock, as on the board. The image was fresh (built the same day at 14:40:33); every `/etc` file in it carried that time. Three boots, two reboots 10 minutes apart:

| Boot | Clock at the boot (first `logread` line) | True boot (container now − uptime) | Behind | File that set it |
|---|---|---|---|---|
| 1, the flash | 14:40:37 | 16:19:53 | 5956 s (99 min) | the image's `/etc` files, 14:40:33 |
| reboot 1 | 14:41:00 | 16:31:01 | 6601 s (110 min) | `/etc/config/dhcp` 14:40:57 |
| reboot 2 | 14:41:01 | 16:42:12 | 7271 s (121 min) | `/etc/board.json` 14:40:58 |

At the first boot https-dns-proxy started at the image's date (still within both certificates), rewrote `/etc/config/dhcp` at 14:40:57 and dnsmasq asked it; NTP set the clock right within seconds ("Updating dnsmasq config": 1, before NTP). At both reboots nothing wrote `/etc` with the right time: the proxy kept the dnsmasq settings (feed patch `0005`; "Updating dnsmasq config": 0), and `/etc/board.json` was rewritten with the boot's own clock, so it advances only by the seconds of a boot. The clock at each boot was the previous boot's file time, and the lag grew by the real time between the boots (10 minutes here, a week per weekly reboot on the router). With no RTC and nothing in `/etc` carrying the right time, the boot clock never catches up by itself.

**Finding (2026-12-10):** DNS and the time come back within seconds while the clock at a boot lies within the validity of at least one DoH certificate (A–C). Outside it they never come back by themselves (D): every name gets SERVFAIL, NTP cannot resolve its servers, and the clock stays wrong until it is set by hand. Without an RTC the clock at a boot is the newest file in `/etc`: after a fresh flash without the settings or a reset to defaults, the image's date; on a running router, the last write to `/etc`, which a reboot does not renew (above). The certificates are replaced every few weeks to months, and public TLS certificates are getting shorter: at most 200 days for those issued from 2026-03-15, 100 days from 2027-03-15 and 47 days from 2029-03-15 ([CA/Browser Forum Baseline Requirements](https://cabforum.org/working-groups/server/baseline-requirements/requirements/), section 6.3.2, ballot SC-081v3). So an image flashed or reset a few months after its build, and a router whose settings have not changed for a few months, boot into the dead zone. A fix is open.

**An NTP server by address** (a candidate for the fix, measured 2026-12-10): with `162.159.200.1` (`time.cloudflare.com`) and `216.239.35.0` (`time.google.com`) in `system.ntp.server`, case D came back: the clock and names after 4 s, and the clock after 3 s in a repetition. One more run did not come back within 300 s; `ntpd` logged nothing, and the cause is not known.

**Decision (2026-11-03; the reboot fix 2026-12-07):** DoH as in openwrt-ax3200: two instances, no fallback to the ISP's DNS, libcurl with HTTP/2, the feed patches `0001` (backup of an empty server list) and `0005` (the settings kept across a reboot).

## 15. The 4pda thread

The [4pda thread of the Archer A5](https://4pda.to/forum/index.php?showtopic=964235), read in full on 2026-11-06: 48 pages, 954 posts from 2020-01 to 2026-11-05. It also covers the A5 v6. These are reports of users: unchecked, without a method, often without the firmware named. Posts are cited by number (`…&view=findpost&p=<number>`).

**Revisions of the hardware.**

* A5 v4, v4.2, v4.20 and C50 v4 are one device with one firmware (93090750, 95913551, 96633162, 138954237): the C50 v4 images of OpenWrt and Padavan install on all of them.
* A5 v6 / C50 v6: MT7628AN, MT7613BEN for 5 GHz (OpenWrt: `kmod-mt7615e`, `kmod-mt7663-firmware-ap`), the same RAM, an XMC XM25QH64 or Winbond W25Q64JVSIQ flash (138937176, 124588270). The OpenWrt images of the C50 v6 run on it (24.10.0 reported stable, 141870180, 144997818). A C50 v4 image boots on a v6 but without 5 GHz and is unstable (141870180). A v6 goes back to stock with the TP-Link file without its first 512 bytes (145088319). A v6 has no WPS LED (142254546); the TFTP recovery of the v4 waits for that LED.
* **Flash chips on the v4:** GigaDevice GD25Q64 (the unit of the tests, `c84017`), Winbond W25Q64 (an A5 v4, 2024: 132916772 on the photo of 132914707), cFeon QH64A-104HIP, i.e. EN25QH64A (an A5 RU v4.20 from 2019, 139572696). A guide of 2020 had the chip of its v4.2 missing from the CH341A list and used the W25Q64FW entry (101421749).

**The SPI clock against these chips** (datasheets; the build reads the flash with plain `Read Data` `03h`, since the device tree has no `m25p,fast-read`):

| Chip | JEDEC | `Read Data` (`03h`) up to | `Fast Read` (`0Bh`) up to |
|---|---|---|---|
| GigaDevice GD25Q64C (the unit of the tests) | `c84017` | 80 MHz | 120 MHz |
| Winbond W25Q64JV | `ef4017` | 50 MHz | 133 MHz (104 MHz at 2.7–3.0 V) |
| Winbond W25Q64FV | `ef4017` | 50 MHz (33 MHz at 2.7–3.0 V) | 104 MHz (80 MHz at 2.7–3.0 V) |
| cFeon (ESMT) EN25QH64A | `1c7017` | 50 MHz | 104 MHz |
| XMC XM25QH64C (A5 v6) | `204017` | 66 MHz | 133 MHz |

* **64.4 MHz is above the specification of the Winbond and cFeon chips for `03h`** (50 MHz). The test of [section 12](#12-tests-on-the-router) only shows that the GD25Q64 of the unit of the tests reads correctly. A unit with one of the other chips may read wrong data, depending on the chip and the temperature: squashfs errors (programs that crash) or, in the overlay, JFFS2 errors that can cost the settings. The other commands (status, write, erase) are specified up to 80–133 MHz on all of them.
* **Two clocks are within the specification of all five chips:**
  - **64.4 MHz with `m25p,fast-read`**: `0Bh` is specified up to 104 MHz or more on all of them, and spi-nor then sends one dummy byte per read. Ten MT7628 boards of the tree read their flash this way with `spi-mt7621`, among them the TP-Link Archer MR200 v5/v6 and TL-MR3020 v3 (50–58 MHz). It needs a test image (the property is read at probe) and `spitest.sh` on the unit of the tests.
  - **48.3 MHz (divider 4) with plain reads**: within 50 MHz; `spitest.sh` read at 2.05 MB/s instead of 2.22 MB/s at 64.4 MHz.
* 96.7 MHz with `Fast Read` would be within the specification of all but the W25Q64FV at 2.7–3.0 V, but the gain measured at it was small (2.43 MB/s) and the board was not tested there with `0Bh`.

**Installation and recovery** (adds to [section 1](#1-hardware-flash-layout-and-installation)):

* TFTP recovery: switch the firewall of the computer off (142294537); `tftpd64` shows the progress in its log tab (101616776); hold reset first, then power on (101616776). Padavan is installed by TFTP, not in the stock web interface; uploaded there it leaves the LEDs blinking (138837069, 138928589).
* After a TFTP flash of OpenWrt 25.12.5, one A5 accepted no older version: they flashed but did not boot, the power LED blinking or lit (144976222, 145003241). Unexplained. Another user had the reverse: 23.05.5 by TFTP left the power LED dark, 19.07 installed fine (134595184). A flash chip that older kernels do not know would explain the first case; this is a guess.
* Bricks are brought back with a CH341A and a full dump; a dump of another unit brings the other unit's MAC addresses and Wi-Fi calibration (138472848). One rescue needed a new network cable after the programmer (132977108).
* TP-Link has removed the RU firmware from its Russian site; the Kazakh site still has it (141121347, 144652894, 144653251); the thread's first post keeps the EN firmware for TFTP.

**Problems reported** (stock firmware unless stated):

* **Wi-Fi drops:** clients lose internet access while staying connected, most often on 5 GHz, on the stock firmware of every year (100119533, 103253570, 110983164, 141982488, 142371304); on 2.4 GHz up to 20 drops a day for one user (107035803); with an 80 MHz client almost unusable (100119533, 2020). OpenWrt 19.07.2–19.07.4 was worse there: both networks disappeared and the router rebooted (100119533). The first post (a 19.07 snapshot, 2020): 2.4 GHz no longer slowed down, 5 GHz no longer dropped (94344439).
* **2.4 GHz slow:** ≤10 Mbit/s for downloads on OpenWrt 22.03 on every device, 5 GHz fine (120710709, 2023); 5–20 Mbit/s on a PC (125345305, 2023, firmware not named); a smart TV at 5–6 Mbit/s while phones get 70–80 (141638331, 2026, A5 v4); the stock update of 2020 doubled the range of 2.4 GHz for one user and stopped its drops, not those of 5 GHz (103253570, 103985252).
* **Heat:** Wi-Fi losses and ping spikes under load, cured by heat sinks glued to the chips (110131495, 116454322, 127765131); 21.02 said to run hotter than 19.07 (112984489, 137494869).
* **Failing hardware:** units of v4.20 with a dead SoC (139572696, 142037761); spontaneous resets to the factory settings (142532226, 145067110), blamed on capacitors or the flash; a new power supply helped one user of another TP-Link, not the one here (141984440, 142372054).
* **LuCI slow** on OpenWrt 22.03.3: 30–40 s per page against 3–10 s on a TL-WR841N v4 (121058528, 2023). Consistent with the flash at 10 MHz and the memory pressure of [section 12](#12-tests-on-the-router).
* **WAN MAC address:** on OpenWrt 19.07 the override in LuCI did not take effect for some (94544290, 95397753, 108716086), for others it did (95416538) or worked after setting it over SSH (109214862). Russian ISPs often bind a contract to a MAC address.
* **Space:** free space on the official images: 19.07.9 about 3.6 MB, 21.02.7 about 2 MB, 24.10.2 about 1 MB (137917361); on 2024 OpenWrt the overlay did not hold the Russian translation (131838373). Users drop IPv6 to fit `pbr` and `dnsmasq-full` (145016747) or fit AmneziaWG with routing by an IP list (145062418).

**Speeds reported** (about 15 posts; almost all speedtests of a phone against a plan of 100 Mbit/s, so nothing above about 95 Mbit/s could show; no iperf, nothing between LAN and Wi-Fi or between two Wi-Fi clients; down / up in Mbit/s):

* Stock: 2.4 GHz 67 / 80 next to the router, 11.5 / 14 through two walls; 5 GHz 93 / 94 next to it, 26 / 41 through two walls (91002317, 2019). 5 GHz 80 both ways to a box at 2 m (91372748), about 95 both ways in a flat of 50 m² (100786167), 45 / 90 on a phone (95644529); 2.4 GHz 45 / 45 on phones at a plan of 70, 30 / 25 on a laptop at 5 m (96393789); the download half the upload at 20 and 40 MHz (95397753, 95418812); Wi-Fi about 50 against 90+ on the cable (134662498, 2025); 70–80 on a laptop and phone, 5–6 on a smart TV (141638331, 2026).
* OpenWrt: the 19.07 snapshot of the first post faster than stock, the download still 10 Mbit/s below the upload (95418812); 19.07.x 2.4 GHz 40–60 through a concrete wall, 60–80 on the cable (111088790); a laptop of 2008 at 3–4 / 15 on 2.4 GHz while other devices got 50+ (98195615); 22.03 2.4 GHz ≤10 during downloads (120710709). No numbers for 23.05, 24.10 or 25.12; 25.12.5 "seemed slow" (144976222).
* Padavan "clearly faster on Wi-Fi than any OpenWrt", without numbers (112460839).
* The download (the router sending to the client) below the upload shows up on the stock firmware and on OpenWrt of 2020 alike: the direction that is CPU-bound in mt76x02 on this build ([section 12](#12-tests-on-the-router)).

**What users want:** a VPN for chosen sites only (YouTube, Instagram) with a separate DNS for them (132756054, 145016747, 145062418); DPI circumvention, which a Padavan build offers (135280678, 140811156). Padavan (`padavan-ng`, `TPLINK_TL_C50-V4`) is the alternative the thread recommends in 2025–2026: "everything works, nothing drops" (143654641), though 5 GHz did not start for one user (134636953).

**Decision (for this build):**

* The SPI clock: the decision of 2026-11-05 holds only for the GD25Q64; since 2026-11-06 the clock is chosen by chip at boot ([section 12](#12-tests-on-the-router)). The test of 2026-11-06 ([section 12](#12-tests-on-the-router)): 96.7 MHz fails on the unit of the tests even with Fast Read, so 64.4 MHz is its highest clock, and the timing of the controller leaves the cFeon chip without a datasheet margin at 64.4 MHz.
* The README: the v4 only, how to tell a v6 (label; no WPS LED), the firewall of the computer for TFTP, a full dump first; a check of the WAN MAC override in LuCI before the release.
* The questions in the thread on 2026-11-05 about Wi-Fi speeds on other units had no answers yet.

## 16. The OpenWrt forum

The [porting thread of the Archer C50 v4](https://forum.openwrt.org/t/support-for-archer-c50-v4/20174) (119 posts, 2018-08 to 2020-01) and 30 other topics of the forum about the C50 v4 and A5 v4 (search for "c50 v4", "c50v4", "archer a5"; 2017–2026, about 520 posts), read on 2026-11-06 together with the C50 page of the wiki (last edited 2026-09-02). Topics are cited by number (`forum.openwrt.org/t/<number>`), posts by `#`.

**Hardware and firmware.**

* The C50 v4 is the C50 v3 (same PCB, FCC ID TE7C50V3, ESMT M14D5121632A); the difference is the split bootloader (20174 #7–#17). The A5 v4 and v4.20 run the C50 v4 images (96083, 24.10.2 with 2 MB free in 2025), and so does the C50 v5 / A5 v5 (53575 #138). The stock firmware is the same file for EU, BR and CA (wiki). The Mercury MAC1200R v2 is the same hardware (20174 #75).
* Flash: U-Boot of a C50 v3 reports `GD25Q64B` (`c84017`, 20174 #12); the wiki names a Winbond W25Q64BV as an example. Both fit [section 15](#15-the-4pda-thread): GigaDevice and Winbond in the same family.
* The stock firmware of the A5 v4 runs an SSH server that gives no shell (105195). The MT7628 has no temperature sensor that Linux can read (76423). A USB port can be soldered on and works with 22.03 (136564), outside what OpenWrt supports.
* The board name was `tplink,c50-v4` until 2021; a sysupgrade from such an image refuses the new name without `-F` (95439). The image of 25.12 lists the old name in `SUPPORTED_DEVICES`, so it is accepted.

**Installation and recovery** (adds to [section 1](#1-hardware-flash-layout-and-installation)):

* The TFTP recovery of the factory bootloader runs `tftp 0x80060000 tp_recovery.bin; erase tplink 0x20000 0x7a0000; cp.b 0x80080000 0x20000 0x7a0000` (155969 #11): it skips the first 128 KiB of the file and writes the rest from flash offset `0x20000`. That is why a recovery file for the v4 starts with 192 KiB of zeros, and why the stock file without its 512-byte header alone fails on the v4 (155969 #15; "TP-Link partially broke TFTP recovery with the v4", 20174 #17).
* Back to stock from OpenWrt: the stock file without its first `0x20200` bytes (the header and the second bootloader), installed with `sysupgrade` (20174 #77, #88; 46890 #30).
* Recovery failed with a TFTP server on Ubuntu and worked with `tftpd64` on Windows (20174 #63); bad cables and the firewall of the computer are the usual causes (155969 #10, 205754 #27). A router showing only the power LED after a flash may simply run OpenWrt with Wi-Fi off and wait at 192.168.1.1 (205754).
* A flash wiped or written without its `radio` partition loses the calibration for good: 5 GHz then fails, the advice is a calibration of a unit with a close serial number at best (222057, 222340, 45538 #6).

**Wi-Fi problems on OpenWrt, by release:**

* **2.4 GHz range** (2020 to 19.07.6): some units lost the connection a few metres away, 1 Mbit/s or less on 2.4 GHz; the stock firmware reached 5.5 times the distance (53575 #27). Cause: `0x7600` as the chip ID in the EEPROM, which `mt7603_check_eeprom()` rejected, so the driver ran on default calibration (53575 #49). Fixed in 19.07.7 (mt76 pull 442/491); already in [section 1](#1-hardware-flash-layout-and-installation). One A5 v4.20 still had poor 2.4 GHz with the patched image (53575 #87–#89), unexplained.
* **Reboots with 12–15 or more Wi-Fi clients** on 19.07.4, from a regression of `mtk_soc_eth`; fixed in 19.07.5 (53575 #92–#104). Random reboots every few days on 19.07.4 stopped with 19.07.7 (53575 #133, #147). A weak power supply was suggested, not shown (53575 #99).
* **DFS channels of 5 GHz did not start** (19.07, 2020–2021): 52–64 and 100–140 left the radio "not associated"; 36–48 and 149–165 worked, and a change away from 36 needed a reboot (53575 #94–#95, #139–#146).
* **2.4 GHz stops under heavy traffic** until a reboot, 5 GHz fine: 21.02.3 and 22.03.0-rc4 (53575 #155); after about 12 hours on 21.02.1 (117508), "after some hours" on 21.02.1 (114414). This looks like the hang of mt7603 under load seen on 2026-11-03 ([section 12](#12-tests-on-the-router)).
* **Speed:** after 24.10 "both ways dropped from 95 to 60–70 Mbit/s" (117508 #3, 2025); 2.4 GHz 18 Mbit/s on 21.02-rc2 (53575 #150); memory leak after 30 days and a slower LuCI on 21.02 (53575 #154); 5 GHz capped at 17 dBm on one release (53575 #119); random 2.4 GHz disconnects on every firmware for one user (53575 #134).
* **The C50 v4 as a 5 GHz client** (WISP, relayd or routed client, 2019): uploads of 0.2–2 Mbit/s while other devices on the same network got 80 (46890); reproduced on MT7621 routers with relayd (46890 #33–#35).
* **The A5 v6** (other hardware) stopped answering authentication requests after 1–7 days until a reboot, with nothing in the logs (165221, 2023). The SAE retries of the phone on 2026-11-03 ("did not acknowledge authentication response") are another symptom on another radio; kept in mind.

**Performance of mt76 against the MediaTek driver** (5731, 2017, LEDE, iperf3; the router is not named, its author used an MT7621 and an MT7628 board): router receiving 342 Mbit/s (one stream) / 623 (eight) with mt76 against 301 / 483 with the MediaTek driver; router sending 51 Mbit/s with mt76 against 280 / 477. The MT7603: receiving 75 / 94 against 101, sending 35 against 38 / 44. mt76 has changed much since (in December 2017 an MT7621 router sent 250 Mbit/s with it at VHT40), but the direction that was weak then is the one that is CPU-bound on this router now ([section 12](#12-tests-on-the-router)).

**OpenVPN:** about 12 Mbit/s over Ethernet and 9.6 over Wi-Fi on a 2019 snapshot (20174 #116). The WireGuard measurement of this build is still to come.

**Decision (for this build):**

* Checks on the router still to do: a DFS channel on 5 GHz, the WISP upload, and the 2.4 GHz hang under heavy TCP traffic, which the forum reports on 21.02 and 22.03.
* The README: a router with only the power LED lit after the installation is probably fine (Wi-Fi of the official images is off, this build turns it on); TFTP from Windows with `tftpd64`.

## 17. Firmware updates from LuCI

**Decided on 2026-11-17** by the owner: firmware updates from LuCI as in openwrt-ax3200, with its release workflow, before the first release, so that a router of the first release can already update itself.

**Design** (`package/a5v4/luci-app-fwupdate`, after the package of openwrt-ax3200; the package is now the shared module described in *The shared updater module (2026-12-23)* below — the design here describes the first package):

* **The check.** A minute after boot and then once a day (configurable) the router reads `release.json` of the latest GitHub release of the repository named in `/etc/a5v4_release`. A newer release gets a notice on the Overview page; the update page lists the changes since the installed release and installs it with one button, with or without the settings. A release marked `reset` installs only without the settings, one marked `manual` not with the button. Everything stays in `/tmp`; a check never writes to the flash.
* **No packages.** This image has neither a package manager nor Attended Sysupgrade, so the reinstall of the user's packages of openwrt-ax3200 is left out. An update keeps the settings as *System → Backup / Flash Firmware* does.
* **`curl` instead of `uclient-fetch`.** The image has `curl` with `ca-bundle` for travelmate and DoH, and no `uclient-fetch` ([section 10](#10-what-the-image-leaves-out)); curl needs none of the uclient patches openwrt-ax3200 needed for GitHub's long header lines. Its exit codes for name resolution, connect, timeout, broken transfers and TLS (also a clock not yet set by NTP) count as no connection, which is tried again three times a minute apart, then hourly; 22 is an HTTP error, 23 a full `/tmp`. A GitHub URL may only redirect to HTTPS.
* **Memory, not the size of `/tmp`.** `/tmp` is RAM: an image there takes its size from `MemAvailable` until it is installed or discarded, and below about 6 MB the router reads its programs from the flash again and again. The download is refused unless `MemAvailable` covers the image and **6 MiB**; the page then says how much is available and needed.
* **The page cache is dropped before the memory check.** `MemAvailable` leaves out up to half of a file cache of up to 20 MB (the low watermark is 10 MB with `min_free_kbytes` 8192), although clean cache is freed as soon as a download needs it. `download` therefore writes `1` into `/proc/sys/vm/drop_caches` after `sync`, as `sysupgrade` does. The freed pages reach `MemAvailable` only over about a minute (they sit on the per-CPU lists first), so right after a drop it reads even lower; the download waits up to 60 s for `MemAvailable` to cover the image, and does not wait when the dropped cache could not make up the difference.
* **The checker** is a shell asleep under procd, as in openwrt-ax3200; `crond` does not run on this router.
* **The notice on the Overview** adds one call to the batch of every refresh of that page, which reads the status file of the last check.
* **The support link** (the owner, 2026-12-19, as in openwrt-ax3200): one line under the description of the update page, "☕ Enjoying this build? Support the project". The link is the build's (`CONFIG_FWUPDATE_SUPPORT_URL` in `a5v4.config`, written to `/usr/share/fwupdate/build.json`) until a `release.json` names another one in `support.url`; `""` there hides the line, and anything but an https URL of at most 200 characters without whitespace, quotes or angle brackets is ignored. So a release can change or hide the link without new firmware *(bench)*. Cost: `root.squashfs` +828 bytes, the image unchanged (6619433 bytes).
* **The release in the firmware version** (the owner, 2026-11-17): on every flash `99-a5v4-defaults` puts the release after the version in `/usr/lib/os-release`, so that the Overview shows e.g. "OpenWrt 25.12.6 r33311-981c978eff a5v4-r1". A local build keeps the version as built *(bench)*.

**Measured on the router** (2026-11-17; first the scripts from `/tmp`, then the images of one commit as test releases r1 and r2, r2 installed by the router itself from a test server):

| | Result |
|---|---|
| `curl` to a GitHub release asset | 2 redirects, TLS verified (HTTP/2), 1.0–1.45 s, 0.87 s of it the TLS handshake |
| A check without a release on GitHub | `http 404` in 1.7 s; the page says that there is no release yet, and the checker sleeps for a day |
| `MemAvailable` before / with the image (6.55 MB) in `/tmp` / lowest during the checks / after it is deleted | 19.9–20.3 / 13.3–13.6 / 12.9 / 20.3 MB within 30 s |
| Download and checks (SHA256, `validate_firmware_image`, `sysupgrade -T`) | 4.2–6.0 s from a server in the VPN |
| The checker asleep | about 0.14 MB (`sh` and `sleep`, 44 kB private each, page tables, stacks) |
| The plugin's `notice` / `status` | 0.12–1.4 ms / 1.8–2.6 ms |
| The Overview batch with the real rpcd (20 rounds) | 1070–1080 ms against 1066 ms before the package, within the spread between boots; rpcd +48–60 kB private |
| The update r1 → r2 by the router | the notice appeared; download and checks 27 s; `MemAvailable` 18.5 MB before, 11.2 MB lowest; back on r2 in 3 min 26 s with the settings kept, and its first check found it up to date |
| `MemAvailable` after that update | 13.2–14.3 MB in the first 10 min, with 19 MB of page cache, half of it left out of the estimate: a download (12.5 MB needed) would have had 0.7–1.8 MB to spare. Hence the drop of the cache |

The drop of the page cache on r2 (from `/tmp`, no flash):

| | Result |
|---|---|
| At idle, three drops a minute apart | the first freed 12.5 MB of file cache in 0.78 s; `MemAvailable` 13.6 MB right after it and 19.6 MB a minute later; the next two freed almost nothing |
| The cache filled again (17–22 MB), then dropped | the drop took 36 ms; the freed pages reached `MemFree` over about a minute |
| A download with the fixed script (cache filled first) | `MemAvailable` 15.4 MB before the drop, 12.8 MB right after it, which covered the 12.5 MB, so no wait; 11.2 MB lowest; download and checks 10 s |
| LuCI right after a drop | the first Overview HTML 3.8 s (then 0.19 s), the first batch 2.5 s (then 1.07 s): the router reads its files from the flash again once |

* With the margin of 6 MiB a router with the 16–20 MB of a release image at idle keeps 9.6–13.6 MB with the image in `/tmp`, clear of the 6 MB where it starts to read the flash again; the download of this image is refused below 12.5 MB available.
* **Cost:** `root.squashfs` +11 KiB (the package 12 KiB as `.apk`, its Russian translation 3 KiB); the image stays at 6401 KiB, the growth fits into its last erase block. Nothing else came in: `curl`, `ca-bundle` and the ucode modules were in the image. The flash of r1 put 8 KiB into the overlay (the copy of `os-release` and `/etc/config/fwupdate`).
* **On the QEMU bench** *(bench)*: the checker at idle, the check with a test server (two newer releases, their changes and the strictest method), the notice over LuCI's JSON-RPC, the download with its size, SHA256 and memory checks, no connection. `sysupgrade -T` cannot validate a malta image (no `platform_check_image`); the validation of a real image is left to the router.

**Decision (2026-11-17):** as above. The checker stays (0.14 MB, below the bar of 0.3 MB of the task's brief). The margin of `MemAvailable` is 6 MiB, read after a drop of the page cache (`1`) and a wait of up to 60 s for the freed pages. The release goes into the firmware version (the owner, 2026-11-17).

### The shared updater module (2026-12-23)

**The owner's decision (2026-12-23).** Take over the modular firmware updater of openwrt-ax3200 (the state of its R18) as `package/a5v4/luci-app-fwupdate`, improve the module itself where it still named the AX3200 or lacked something this router needs, so that both builds keep one code, and set this build up only through `a5v4.config`. openwrt-ax3200 took the improvements on 2026-12-25; the module is the same in both builds since then.

**What changed in the module** (one commit each, no device in it):
* **The top-level menu is an option** (`FWUPDATE_MENU`): the node is `admin/<id>`; without a title the page stays under *System* at order 71 as before. `preload/fwupdate.js` no longer names a path.
* **The lowest rollback release is an option** (`FWUPDATE_ROLLBACK_MIN`): `rollback_min` in `build.json` and, filled in by the Makefile and `fwupdate-updater.py`, in `ucode/fwupdate/defaults.uc` of the installed code and of the updater package. Precedence: `release.json`'s `rollback_min`, then `build.json`, then `fwupdate.defaults`; none: no rollback offered (the `later(null, …)` throw is gone). `defaults.uc` stays in the source tree with the line `export const rollback_min = '';`, replaced exactly once; the module loop of `ax3200-update.sh`, which follows every `from 'fwupdate.<name>'`, finds it.
* **The memory test is an option** (`FWUPDATE_MEMCHECK`, `features.memcheck`): our test from this section moved into the module as `common.room_for`, one implementation for updates and rollbacks: `MemAvailable` for the image + 6 MiB after `sync` and `drop_caches` `1`, wait up to 60 s inside the 840 s download, `mem` (`needed`, `before_drop`, `waited`, `available`) in `download.json`, the error text with megabytes available and needed. Off: `df` and 16 MiB as before.
* **`usign` depends on the self-update** through Kconfig (`+FWUPDATE_SELF_UPDATE:usign`, i.e. `select PACKAGE_usign if FWUPDATE_SELF_UPDATE`), because `.config` is not read while packages are scanned; a line in the seed is not needed.
* **The updater package finds its module** with `package/*/luci-app-fwupdate` (`fwupdate-package.sh`).
* **No device names** in comments, help texts and descriptions; examples may name one.
* **From openwrt-ax3200 (2026-12-25):** the menu template lies outside `root/` as `menu.json.in`, so that `i18n-scan.pl` does not take its placeholders for strings to translate; an open update page opens itself again when another updater package becomes active (the page picks its code when it opens, so before it kept the old code until somebody reloaded it).
* **The packages code and comments stay out of the image:** with `PACKAGES` off the files are removed and the `BEGIN PACKAGES`/`END PACKAGES` blocks of `common.js`, `page.js`, `notice.js` are cut by the Makefile and by `fwupdate-updater.py`, as are the packages branches of the loaders; and for every build the whole-line `//` comments of the installed ucode and launchers are emptied (the lines stay, so error line numbers still match the source; `#!` stays; source tree and updater package keep the comments). On this build that saved about 5.8 kB of `root.squashfs` (4,641,572 -> 4,635,796 B on the builds measured).

**This build's setup** (`a5v4.config`; the module's Kconfig options): `ID="a5v4"`, `NAME="Archer A5 v4 / C50 v4"`, `MENU="Archer A5 / C50 v4"` (top-level *Archer A5 / C50 v4* → *Build updates*, `admin/a5v4/fwupdate`; `admin/system/fwupdate` stays a hidden alias), `PROTECTED=""`, `PACKAGES` off (the image has no package manager), `SUPPORT_URL` as before (`https://dreyk007.github.io/support/`), `SELF_UPDATE` and `CACHE` on, `ROLLBACK_MIN="v25.12.7-a5v4-r1"`, `MEMCHECK=y`, `PUBKEYS` empty until the owner makes the keys (the build warns; no key is in the image, and a signed package is then not fetched: bench). `usign` comes into the image by the dependency. The old single-build page/launcher and `.github/scripts/a5v4-release-json.py` are gone; the shared release script runs with `--id a5v4`, the workflow takes `rollback_min` as an input (default `v25.12.7-a5v4-r1`), builds and signs `fwupdate-<tag>.tar.gz` when `FWUPDATE_SIGN_KEY` and `CONFIG_FWUPDATE_PUBKEYS` are set (otherwise it warns and the release goes out without the package), and `fwupdate-sign-test.yml` is the signing test workflow. The `release.json` schema is the old one plus `rollback_min` (and `updater` when a package was signed); the updater of r3 reads it unchanged (hand test).

**Sizes and RAM** (25.12.7 ramips/mt76x8 build at the shared module; QEMU malta values compare builds only):
* Image: 6,619,433 B (6465 KiB), unchanged; free for settings 1151 KiB (the approved shrink to 1087 KiB is not needed). Kernel in flash 1930 KiB (kernel file 1,976,214 B).
* `root.squashfs`: 4,635,824 B (4528 KiB) against 4,610,162 B (4503 KiB), +25,662 B. The numbers are one build of this change; the commit hash is embedded in `/etc/a5v4_release`, so `root.squashfs` and the kernel binary differ by tens to a few hundred bytes between builds. `usign` is the only new package in the manifest (166 -> 167 lines); its `/usr/bin/usign` is 20,504 B in the rootfs (with `/lib/apk/packages/usign.list`, 32 B; the `.apk` is 10,837 B). In the sysupgrade image the squashfs starts at offset 1,976,728 (the `hsqs` magic in the image; the kernel file of 1,976,214 B leaves out the header and padding). The last 64 KiB block ends at 6,619,136; after the comment emptying (which saved about 5.8 kB of `root.squashfs`) 6,584 B are left in it (1,976,728 + 4,635,824 = 6,612,552) against 948 B before the emptying; with two throw-away public keys `root.squashfs` is 4,636,204 B and 6,204 B are left (380 B of the block).
* QEMU malta (TCG; compare builds only): `rpcd` (RssAnon private / VmRSS resident, page tables 20 kB) after the boot 564/2048 kB with the old updater, 576/2060 kB after one `status` call; with the shared module 648/2148 kB and 664/2164 kB. One `fwupdate check`: old 0.78 s with lowest `MemAvailable` 10,784 kB; new 0.35 s with 15,812 kB (a first run under load took 1.99 s and 15,076 kB; TCG timings vary). Only the shared module, with a throw-away key and the cached package: `fwupdate updater boot` during the boot 1.97 s with lowest `MemAvailable` 13,392 kB (active with `source: cache` afterwards), at idle 1.78 s with 13,592 kB; `fwupdate selftest` alone 1.15 s. The selftest during the boot stays well below the launcher's 30 s deadline; no change proposed. Checker asleep: `fwupdate-daemon` 44 kB private / 1.1–1.2 MB resident, its `sleep` 44 kB / 0.9–1.0 MB, page tables 16 kB each (the same shell as before).
* On the QEMU bench the module passes its section: menu and alias, page title, no packages code or messages, update check/notice/support, download (size, SHA256, memory test with `mem`, progress, cancel, reuse), rollback list with, without and a foreign `rollback_min`, rollback download with the memory test, a cancel during the memory wait for update and rollback, a rollback to a stubbed `sysupgrade`, the off switch and on again, no keys, a signed package taken, a wrong signature refused, a crashing package with the built-in fallback and its bad mark across a reboot, and the cache after a reboot without a connection.

**Decision (2026-12-23):** take over the shared module and its options as above; `usign` in the image; the top-level menu *Archer A5 / C50 v4*; rollback down to `v25.12.7-a5v4-r1`; `MEMCHECK` on; comments emptied in the image; keys and the GitHub secret are the owner's next step (exact steps in the module `README.md`, *Signing and the keys*).

## 18. WAN link watch

**The problem.** After two outages of the ISP's equipment (2026-11-06 and 2026-11-17) the router did not regain internet access when the line came back; only a reboot or `ifup wan` restored it.

**The cause is in the switch driver.** `rt3050_esw_has_carrier()` of `esw_rt3050.c` gives `eth0` carrier whenever any external switch port has link, and `eth0.1` (LAN) and `eth0.2` (WAN) inherit it. While a device is plugged into a LAN port, the loss of the WAN port's link changes no carrier, so netifd and `udhcpc` never learn that the line went down and came back, and `udhcpc` keeps the old lease until its next renewal. PPPoE recovers by itself (`ppp.sh` keeps LCP echoes), DHCP and L2TP over a DHCP WAN do not.

**Measured on the router** (read-only, 2026-11-17/19):

| | Result |
|---|---|
| Carrier changes of `eth0.2` | 0 after 31 h (`eth0`: 5, at boot and switch resets) |
| The ISP's DHCP | a 6 h lease renewed every 3 h; after an outage two renewals went unanswered, so the recovery took up to about 5 h |
| `swconfig dev switch0 port 0 get link` | reports the port's own link |
| One poll | 13 ms, about 0.09 % CPU every 15 s |
| RAM of the daemon | about 0.16 MB (`sh` and `sleep`; bar: 0.3 MB) |
| Flash | `root.squashfs` +3 KiB (bar: 4 KiB); the image stays 6401 KiB |

**Design** (`a5v4-wan-watch`): on by default (`START=99`, procd with `respawn`), off with `a5v4.network.wan_watch='0'`. It finds the WAN switch, its untagged non-CPU port(s) and every enabled interface on the WAN device from `/etc/config/network` and `/etc/board.json`, and stays idle without polling when `wan` is no switch VLAN (a Wi-Fi uplink, no `wan`). It polls the port every 15 s, takes the first poll as the baseline (no restart at boot), and when a port that was down comes back it logs one line and calls `ifup` once on each WAN interface. L2TP over a DHCP WAN follows through netifd's host dependency. `network reload` resets the switch and holds the WAN port down for about 1.6–2 s (the WAN isolation of the build), so a new down reading is confirmed after 5 s. A drop shorter than a poll can pass unseen, which is acceptable for power cuts and re-plugs. Test-only options let the QEMU bench, whose malta has no switch, feed the link from a file.

**DSA.** Mainline Linux 7.3 has a DSA driver for this switch (`drivers/net/dsa/mt7628.c`), with a netdev and carrier per port, but OpenWrt has not moved `mt76x8` to DSA yet; the service is a stopgap until then.

**On the QEMU bench** *(bench)*: 10 checks: idle without a switch; 3 s drops in every phase of the cycle restart nothing, a drop over two polls restarts once; no restart while the link stays up; DHCP recovery on a new range with `wan6` and a log line; the option off stops it, and the control without it keeps the stale lease; PPPoE and L2TP over DHCP recover after a flap.

**On the router** (2026-11-19, r3): no restart at boot, about 0.17 MB of RAM, 13 ms per poll; `network reload` held port 0 down for 1.67 s, no restart. With port 0 disabled for 60 s, `eth0.2` kept its carrier, `wan` its address and `udhcpc` its PID, which confirms the cause; 12 s after the link returned the service restarted `wan` and `wan6`, and `wan` had a new lease 15 s after the link.

**Decision (2026-11-19):** poll the WAN switch port every 15 s and restart the WAN interfaces when it comes back after being down; on by default, off with `a5v4.network.wan_watch='0'`. No kernel patch, no DSA backport, no ping watchdog.

## 19. Automatic channel selection

The sources of `mt76`, `mac80211`, `hostapd` (2025.08.26) and `wifi-scripts`, with read-only checks on the router (2026-11-19), showed four causes of a slow and skewed `channel auto`:

1. **`mt76x2e` stopped its `mac_work` after a channel change.** `mt76_set_channel()` cancels `phy->mac_work`, and unlike `mt7603e` the `mt76x02` driver no longer queues it again (lost in upstream `f4fdd7716290`). The first channel set comes right after start, so `mac_work` never ran while the access point was up: no survey update, no A-MPDU counters, no MAC reset after a beacon hang, no sweep of stale TX status entries (the TX hang check is a separate work). Fixed by `0333`, since 2026-11-29 the upstream `281d2406` as `0339`; on the router `mac_work` then read its registers about every 100 ms.
2. **The operating channel kept its survey across a software scan.** `__mt76_set_channel()` clears `chan_state` only when it tunes to another channel, so at an ACS scan every other channel held one dwell while the operating one held hours of busy time (seen on the router: about 44 700 s active). `0334` clears it in `mt76_sw_scan()` after reading out the hardware counters; on the router a scan dropped the operating channel from 141.7 s active to 1.3 s. The other readers of the survey in the image (iwinfo, LuCI, travelmate, hostapd's BSS Load) read only the noise or tolerate the reset.
3. **hostapd logged the missing noise floor at every survey.** Neither driver reports it, so OpenWrt's `470-survey_data_fallback.patch` assumes −95 dBm and logged 152 lines per ACS run on 2.4 GHz and 183 on 5 GHz. `471` logs one summary per missing field per run.
4. **The scan time.** hostapd scans 5 times by default (`acs_num_scans`), and a software scan dwells about 110 ms on a passive channel. With `channel auto` the 5 GHz radio came up 34 s later at boot ([section 12](#12-tests-on-the-router)). A longer dwell cannot be asked: nl80211 rejects a scan duration unless the driver advertises `SET_SCAN_DWELL`, which mac80211 does only with `hw_scan`, although its software scan takes the duration as a minimum dwell. `472` adds `acs_scan_duration` (ms, `0` changes nothing) and sends it as an advisory duration; on `mac80211_hwsim` 300 ms raised the dwell from 120 to 310 ms per channel.

**Tuning on the router** (2026-11-19, 5 runs per set; downtime is the time without the access point; `reg_ovlp` is the regret of the choice in points of channel load with 20 MHz overlap, against the best channel):

| Set | Downtime | Choices | Regret |
|---|---|---|---|
| r1, 2.4 GHz, all channels, 5 scans (clean air / evening) | 27.0 / 27.1 s | ch 1 every time | +0.43 points against ch 2 (evening) |
| r1, 5 GHz, all channels, 5 scans | 26.1–26.3 s | ch 100 every time: ch 52 carried its old busy time | — |
| 2.4 GHz `1-13`, 5 / 2 / 1 scans | 27.3 / 13.7 / 8.8 s | 3 3 2 3 3 / 3 3 13 3 3 / 13 3 1 4 1 | 0.04 / 0.75 / 1.53 |
| 2.4 GHz only 1, 6, 11 (several sets) | — | — | 3.25–5.08: ACS cannot survey the neighbouring channels |
| 2.4 GHz `1-11`, 2 scans, default bias 0.8 on 1/6/11 | 11.5 s | 1, 6 or 11 in 1 of 5 | +0.58 |
| 2.4 GHz `1-11`, 2 scans, bias `1:0.6 6:0.6 11:0.6` | 12.2 s | 1, 6 or 11 in 4 of 5 | +1.85 (+0.90 on 1/6/11), within the spread of ch 2 |
| 5 GHz all channels, 5 / 2 / 1 scans | 26.5 / 14.0 / 8.0 s | ch 52 every time with 1 scan | 0.01 |
| 5 GHz with 400 ms dwell, 1 scan | 14.9 s | — | — |

* `471` cut the log to 2 lines per run; `0334` cleared the operating channel at every scan; `472` at 400 ms raised the off-channel dwell from 115 to 405 ms on 5 GHz.
* A visit costs about 0.37 s on mt7603 (channel switch with calibration) and 0.12 s on mt76x2e (no calibration during a scan), plus a fixed 3–6 s.
* Idle CPU and `MemAvailable` with the fixes were no worse than on r1.

**Country limits** (`wireless-regdb` 2026.09.03). The radios are capped at 22 dBm on every channel, so the limit is the lower of 22 dBm and the country's. `min_tx_power=15` in `hostapd_options` makes ACS skip channels limited below 15 dBm and leaves fixed channels alone. That drops the 25 mW SRD channels 149–173, which have no DFS flag in 40 countries (the EU and EEA, CH, MD, ME, MK, BA, AL, IL, ZA); no country has only such channels.

| Country | 5 GHz channels left to ACS with `acs_exclude_dfs '1'` and `min_tx_power=15` |
|---|---|
| `PA` (first-boot default) | all enabled channels (30–36 dBm, no DFS) |
| `RU` | 36–64, 132–165 |
| `UA`, `KZ` | 36–48, 149–165 |
| `BY` | 36–48 |
| `US` | 36–48, 149–165 |
| `DE`, `PL` (EU) | 36–48: 52–140 are DFS, 149–173 are 25 mW |
| `AM`, `BH`, `TG` | none: every channel needs DFS, so the user has to allow DFS (README) |

**Presets and LuCI.** `77_wireless` writes the presets only on a new installation, so `99-a5v4-defaults` adds the missing ones once on an upgrade (`a5v4.defaults.acs`) without touching the user's values. LuCI shows two checkboxes under *General Setup* while `Channel` is `auto`, with `retain`, so that a save with a fixed channel keeps the presets: channels 12–13 on 2.4 GHz, and since 2026-11-26 the upstream *Exclude DFS channels* (openwrt/luci#9295), which replaced the inverted checkbox of the build.

Upstream (2026-11-29): mt76 has the fix of `0333` (`281d2406`, taken as `0339`), not `0334`. OpenWrt main dropped `470` in `4fccf6885a`: hostap's `6d06b4b0781f` ranks the channels by the networks it hears when the survey is insufficient, as on these radios. `471` therefore stays in this build only, and on a series without `470` (OpenWrt 26.x) the presets need a new check. LuCI had a DFS option once before (openwrt/luci#5242, 2021–2023), closed because the field could not be limited to 5 GHz with `auto`.

**Decision (2026-11-19):** fixed channels 1 (`HT20`) and 36 (`VHT80`) stay the default. The build ships the four fixes (`0333`, now `0339`; `0334`; `471`; `472` with `acs_scan_duration=0`), per-band presets for `auto` (2.4 GHz: `channels '1-11'`, `acs_chan_bias '1:0.6 6:0.6 11:0.6'`, `acs_num_scans=2`; 5 GHz: `acs_exclude_dfs '1'`, `acs_num_scans=1`, `min_tx_power=15`; applied once on upgrades) and the two LuCI checkboxes, off by default. Reasons: stock firmwares do the same (channels 12–13 off for client compatibility on FRITZ!Box, DFS off on ASUS, EU auto-selection limited to 36–48 on TP-Link CE firmwares); the bias lands on 1, 6 or 11 in 4 of 5 runs at 12.2 s; one scan on 5 GHz keeps every channel and cuts the downtime 3.3 times; `min_tx_power=15` avoids the EU's 25 mW channels without dropping a channel elsewhere.

## 20. The fixes of openwrt-ax3200, 2026-11-19 to 2026-11-23 (2026-11-29)

**Range.** `c6e5cfe469` (2026-11-19) to `8661c087b1` (2026-11-23), the head of `origin/xq-25.12` on 2026-11-29. Taken here in eleven commits; [UPGRADING.md 1.1 and 1.2](UPGRADING.md#11-this-builds-commits) list the files and who submits them upstream.

| What | Where | From |
|---|---|---|
| ppp and pppoe fixes of Linux mainline | `ramips/patches-6.12/979`–`983` | `ce9b12a1f3` |
| PPPoE GRO of `650` updated to the v7.2 version | `ramips/patches-6.12/984` | `009e2f2b61` |
| flowtable: MAXACK, the CLOSING state, the VLAN/PPPoE checksum | `ramips/patches-6.12/985`–`987` | `3498978777` |
| ppp 2.5.2 → 2.5.5 | `package/network/services/ppp/` | `b30c1b59ae` |
| pppd: quote `reqprefix` and `ip6table`; warn about extra words | `ppp/files/ppp.sh` | `10005f1b6e` |
| ppp6-up: no `<iface>_6` next to a DHCPv6 interface on the link | `ppp/files/lib/netifd/ppp6-up` | `d428012732` |
| netifd sends SIGTERM to its helpers and waits (pppd: PADT) | `netifd/patches/0001`–`0006` | `932916d06d` |
| hostapd: `set_bss_order()` on a BSS that is gone | `hostapd/src/src/ap/ucode.c` | `9660680a22` |
| hostapd: ignore a Deauth/Disassoc TX status after its callback | `hostapd/patches/923` | `f22129b8b0` |
| wifi-scripts: no `acs_exclude_dfs` at 160 and 320 MHz | `wifi-scripts/.../hostapd.uc` | `9a2c126844` |
| https-dns-proxy 2026.10.19 | `feeds-patches/packages/0004` | `e310b7e738` |

`e664f5dd4e` (luci-app-fwupdate: a fetch deadline and the reason of a failure) needed no change: this build's `fwupdate` uses `curl` and has had both since its first commit. `af12f20ac2`, `7fc1734950`, `930a17fe7e`, `14c18d7d56` and `5fe42f254c` were here already; `b1e00dec17` (luci-app-tuning), the mt76 commits of their chips and the documents are not for this router.

**Kernel patches.** `979`–`987` apply with `--fuzz=0` after all generic and ramips patches of the tree; the kernel has the options they need built in (PPP, PPPoE, the flowtable). The modules of the image take the same 504 symbols from the kernel; `a5v4-ksyms.txt` is unchanged.

**Sizes:**

| | image | free for settings | kernel in flash | `root.squashfs` | kernel in RAM |
|---|---|---|---|---|---|
| before (`ad235e8934`) | 6401 KiB | 1215 KiB | 1920 KiB | 4477 KiB | 6432 KiB |
| r4 | 6465 KiB | 1151 KiB | 1920 KiB | 4481 KiB | 6432 KiB |
| differs by | +64 KiB (one erase block) | −64 KiB | 0 | +4 KiB | 0 |

`pppd` grew by 4.4 KiB; the loadable modules stay 19 / 1266 KiB.

**QEMU bench.** The whole bench passed (101 PASS). The changes taken were checked with `--hook`:
* **netifd stop:** with the PPPoE WAN up, `network stop` sends the PADT from the router's WAN MAC and the session comes back after `start`; this is the path procd takes before a sysupgrade (the real sysupgrade was tested by openwrt-ax3200 on its router).
* **ppp quoting:** a PPPoE login with the password `pa ss'w0rd` (a space and a quote) comes up.
* **ppp6-up:** with `wan6` on `@wan` no `wan_6` appears; with `wan6` on the Ethernet device it does.
* **https-dns-proxy** (the bench's WAN NATed to the real DoH servers): through 200 s without WAN link the two proxies keep running, with no exit loop, and answer before and after a 40 s flap.
* **luci-app-fwupdate:** a server that never answers ends the check at its 60 s deadline with the reason in the log.

**On the router.** r4 flashed with the settings kept: both radios up, the clients back, LAN, WAN, `wg0` and DoH working, `dmesg` clean, the configuration unchanged. The WAN here is DHCP, so the ppp, netifd and PPPoE changes are tested on the bench only.

**Decision:** take the fixes; drop each as [UPGRADING.md 1.2](UPGRADING.md#12-carried-until-upstream-has-it) says.

## 21. The NTP server announced over DHCP (2026-12-09)

**Problem.** The build switches the router's NTP server for the LAN on (`system.ntp.enable_server='1'`, `99-a5v4-defaults`), but OpenWrt's dnsmasq sends no DHCP option 42 by itself, so no client learns of the server (found on the router on 2026-12-01).

**How dnsmasq handles it.** `dhcp.lan.dhcp_option='42,0.0.0.0'`; the dnsmasq 2.93 man page of the 25.12 tree (`build_dir/target-mipsel_24kc_musl/dnsmasq-nodhcpv6/dnsmasq-2.93/man/dnsmasq.8`, the `--dhcp-option` entry from line 1332) says at line 1351: `The special address 0.0.0.0 means "the address of the system running dnsmasq".` A non-forced option goes only to clients that ask for it in their parameter request list (option 55): the `--dhcp-option-force` entry (line 1427) says it works like `--dhcp-option` "except that the option will always be sent, even if the client does not request it". OpenWrt's `dnsmasq.init` sends no NTP option of its own; its only NTP lines concern DNSSEC (around line 1147).

**Which clients ask for it** (checked in the clients' sources on 2026-12-09):

| Client | Asks for option 42 | Source |
|---|---|---|
| systemd-networkd | yes, by default | `src/network/networkd-dhcp4.c`: the request option `SD_DHCP_OPTION_NTP_SERVER` is set when `UseNTP=` is on; `systemd.network(5)`: "When true (the default), the NTP servers received from the DHCP server will be used by systemd-timesyncd.service" |
| NetworkManager, internal DHCP client | yes (whether it passes the servers to the system clock was not verified) | `src/core/dhcp/nm-dhcp-options.c`: `REQ(NM_DHCP_OPTION_DHCP4_NTP_SERVER, "ntp_servers", TRUE)`; `nm-dhcp-nettools.c` requests every option with `include` set (line 1430 on) |
| Android | no, not by default | `packages/modules/NetworkStack`, `src/android/net/dhcp/DhcpClient.java`: `DEFAULT_REQUESTED_PARAMS` (line 285) has options 1, 3, 6, 15, 26, 28, 51, 58, 59 and 43, and `getRequestedParams()` adds 108 and 114 and only specially configured options; 42 is missing |

iOS and Windows were not verified from a primary source.

**Cost.** The script grows by 1463 bytes. No package changes. The router image keeps its size (6,619,433 bytes, 6465 KiB of 7616), `root.squashfs` grows by 420 bytes (4,590,582 → 4,591,002), the kernel part by 71 bytes (1,965,557 → 1,965,628; each build embeds the time of its last commit as the kernel build time, so two builds of different commits differ in these bytes even with an unchanged kernel configuration), and the kernel in RAM stays 6432 KiB. RAM at boot: nothing new runs; the option is one line in dnsmasq's configuration.

**QEMU bench** (`tests/qemu/bench.sh`, 2026-12-09). The whole bench passed (102 PASS, no FAIL, no skip): the first-boot defaults check now also requires exactly one `42,0.0.0.0` and the `a5v4.defaults.ntp_dhcp` marker, and the new check has a LAN client ask for the NTP server (`udhcpc -O ntpsrv`) and verifies that it gets `192.168.1.1`. A `--hook` run of the cases of a kept configuration: no option with the server on adds one; a second run keeps one; a by-hand `42,192.168.1.1`, `option:ntp-server,192.168.1.1` and `tag:x,42,192.168.1.1` stay as they are; `142,1.2.3.4` alone gets the option added; the server off adds nothing; and after a dnsmasq restart the LAN client gets `192.168.1.1`. Every case left `uci changes` empty. The `--official` run still passes: 31 PASS and 19 skips, the new check among the skips ("dhcp.lan.dhcp_option of this image announces no NTP server").

**Decision:** the owner decided on 2026-12-09 that the announcement is a build default, with a marker of its own (`a5v4.defaults.ntp_dhcp`) so that a configuration kept from an earlier release gets it too. The test router has an option 42 set by hand since 2026-12-01: after the next flash that keeps the settings it must still hold exactly one, and a Linux client of the LAN must list the router as its NTP server. That check is still to come; the router is read-only until about mid-January 2027.

## Sources

* Datasheets of the flash chips: [GigaDevice GD25Q64C](https://www.espruino.com/datasheets/GD25Q64C.pdf), [Winbond W25Q64JV](https://static.chipdip.ru/lib/072/DOC006072803.pdf), [Winbond W25Q64FV](https://datasheet.sic-components.com/W25Q64FV.pdf), [ESMT (cFeon) EN25QH64A](https://endrich.com/Datenbl%C3%A4tter/Aktive%20Komponenten/EN25QH64A%282AC%29.pdf), [XMC XM25QH64C](https://www.xmcwh.com/uploads/207/XM25QH64C.pdf)
* [OpenWrt Table of Hardware: TP-Link Archer C50](https://openwrt.org/toh/tp-link/archer-c50), [DeviWiki: TP-LINK Archer C50 v4.x](https://deviwiki.com/wiki/TP-LINK_Archer_C50_v4.x), [OpenWrt wiki: IPTV / UDP multicast](https://openwrt.org/docs/guide-user/network/wan/udp_multicast)
* [4pda: TP-Link Archer A5](https://4pda.to/forum/index.php?showtopic=964235): [OpenWrt installation and back to stock](https://4pda.to/forum/index.php?showtopic=964235&view=findpost&p=94344439), [full dump of an A5 v4](https://4pda.to/forum/index.php?showtopic=964235&view=findpost&p=104398753), [recovery with a programmer](https://4pda.to/forum/index.php?showtopic=964235&view=findpost&p=101421749)
* OpenWrt Forum: [Support for Archer c50 v4](https://forum.openwrt.org/t/support-for-archer-c50-v4/20174), [Archer C50 v4 loses internet access after 20' away from the router](https://forum.openwrt.org/t/archer-c50-v4-mac80211-loses-internet-access-after-20-away-from-router-but-maintains-connection/53575), [C50 V4 upload speed issue](https://forum.openwrt.org/t/tp-link-archer-c50-v4-upload-speed-issue-almost-0-mbps/46890), [Benchmark of mt76 and the MediaTek driver](https://forum.openwrt.org/t/bechmark-results-between-mt76-open-source-and-stock-mediatek-on-mt7612e-and-mt7603e/5731), [Firmware update gone bad Archer A5 v4](https://forum.openwrt.org/t/firmware-update-gone-bad-archer-a5-v4/155969), [Hard bricked Archer A5 v4.2](https://forum.openwrt.org/t/hard-bricker-archer-a5-v4-2/222057), [Archer C50 V4 EU – Cannot install OpenWrt](https://forum.openwrt.org/t/archer-c50-v4-eu-cannot-install-openwrt/253206), [Multicast IPTV over wireless](https://forum.openwrt.org/t/multicast-iptv-over-wireless-but-without-client-isolation-possible/111776)
* [Images, ImageBuilder and SDK of OpenWrt 25.12.6 for ramips/mt76x8](https://downloads.openwrt.org/releases/25.12.6/targets/ramips/mt76x8/)
* [Images of OpenWrt 25.12.7 for ramips/mt76x8](https://downloads.openwrt.org/releases/25.12.7/targets/ramips/mt76x8/)
* [openwrt/mt76](https://github.com/openwrt/mt76) (fixes after `39c960c3`)
* OpenWrt: [GCC 15.3.0 in main](https://github.com/openwrt/openwrt/commit/97424f9c860593ad524aff84a2f982b97abfed5f), ["build: always set CONFIG_IPV6"](https://github.com/openwrt/openwrt/commit/832e7b817221d288df76b763ca12c585365db5d8), ["ramips: add support for Archer C50 v4"](https://github.com/openwrt/openwrt/commit/01dcd574a24864c10a9c4df4304a3ce0da5c11a9)
* Linux 6.12.112: [`net/netfilter/Kconfig`](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/net/netfilter/Kconfig?h=v6.12.112), [`arch/mips/Kconfig`](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/arch/mips/Kconfig?h=v6.12.112)
* [AmneziaWG for OpenWrt](https://github.com/Slava-Shchipunov/awg-openwrt), [https-dns-proxy](https://github.com/aarond10/https_dns_proxy) and its [OpenWrt package](https://github.com/openwrt/packages/tree/master/net/https-dns-proxy)
* GCC: `gcc/config/mips/mips-cpus.def` of GCC 15.2.0
