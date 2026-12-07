# TODO

Open work on this fork: what has to be checked and measured,
decisions still open, patches to drop once upstream has the fix, and candidates that were looked
at but deferred. The status of what was submitted upstream is in the table at the end of
[AGENTS.md](AGENTS.md#upstream-contributions); the measurements are in [RESEARCH.md](RESEARCH.md).
Remove an item when it is done, and list the files of a change in
[UPGRADING.md](UPGRADING.md#11-this-builds-commits).

## Checks and measurements

Record the setup, the numbers and the decision of each in [RESEARCH.md](RESEARCH.md).

### Build and QEMU

`tests/qemu/bench.sh` automates the checks marked *(bench)*; extend it when a step adds what it
needs (travelmate tests with the WISP step). The image
never exceeds 7616 KiB; the reference build matched the official image (RESEARCH.md, *Method and
sources*).
- **The ext-dce fixes of GCC 15.3.0** (taken 2026-12-03): the next build rebuilds the toolchain and every
  program. Record the sizes of the image, `root.squashfs` and the kernel against the r4 candidate
  (`9c723be6ca`) and run the bench before the router.
- **Sizes of the open decisions:** busybox applets one by one (a list with sizes is in RESEARCH.md
  section 2).
- **Kernel modules:** `build.sh` stops when the kernel does not export a symbol that a module of the
  image needs (`TRIM_UNUSED_KSYMS`); `mt7603e` and `mt76x2e` load without hardware and `dmesg` shows
  no `Unknown symbol` *(bench)*. After a change of the module set, regenerate the whitelist from
  both builds ([UPGRADING.md section 2.5](UPGRADING.md#25-build-and-check-the-kernel-configuration)).
- **WireGuard crypto:** with a tunnel up, ChaCha20 and Poly1305 are the MIPS assembler versions of
  `kmod-crypto-lib-chacha20` and `-poly1305` (`chacha20-mips` in `/proc/crypto`).
- **IPv6:** a ULA by SLAAC in the LAN and ping to the router over IPv6, `odhcp6c` on `wan6`, the
  IPv6 rules of fw4 *(bench)*; on the router (2026-11-03) the ULA in the LAN and the firewall
  rules, but its ISP offers no IPv6. Still open: IPv6 from an ISP that offers it (a user's report,
  or a DHCPv6 server with prefix delegation on the WAN side of the bench).
- **VPN modules:** `wireguard` and `amneziawg` not loaded after the boot, loaded with a tunnel;
  AmneziaWG without obfuscation against a WireGuard peer, with obfuscation between two
  AmneziaWG interfaces *(bench)*.
- **DoH:** two instances, dnsmasq asks only them, no forced DNS; turned off as the README says,
  dnsmasq asks the ISP's DNS again with no proxy address left, HTTP/2 without errors in the
  log *(bench)*. DoH answers on the router, no DNS in the clear (2026-11-03). Still open: the
  first boot of an image built weeks earlier (the clock starts at the build time, TLS
  needs a valid clock, NTP needs DNS).
- **Services:** DHCP, DNS, PPPoE against `pppoe-server`, the NTP server answers, SSH, LuCI login
  over HTTP, LuCI in Russian, a WireGuard handshake and SSH through the tunnel with netifd's
  WireGuard handler on busybox `ip` *(bench)*.
- **Flow offloading coverage:** `[OFFLOAD]` for LAN → WAN and a PPPoE WAN *(bench)*, WireGuard and
  the WISP client interface. After `wifi reload` the flowtable still holds `br-lan` and, once its
  interface is up again, the WISP client interface *(bench, by hand)*.
- **No IPTV:** no multicast routing in the kernel, and a LAN client that joins a group gets no
  multicast from the WAN *(bench)*. The checks of `igmpproxy` and `udpxy` stay in the bench for an
  image that carries them again (they need `altnet 0.0.0.0/0`, RESEARCH.md section 8).
- **travelmate on `mac80211_hwsim`:** it switches between two upstream networks; when the upstream
  disappears the local access point on the same radio stays up; it reconnects when the upstream
  comes back.
- **GRO and threaded NAPI:** no `gro` option in the configuration, GRO off on `eth0`, on the Wi-Fi
  access point and client (also after `wifi down; wifi up`) and on `wg0`, threaded NAPI on `eth0`
  with its `napi/eth0-*` thread, both again after a reboot, and a device section with `gro '1'`
  turns GRO on *(bench)*.
- **Firmware updates from LuCI:** the checker at idle; with a test server, the check, the notice of
  the Overview page, the download (size, SHA256, the memory check) and no connection *(bench)*. A
  malta image cannot be validated (`sysupgrade -T`): the router does that.
- **watchcat:** off without a rule, its LuCI page and the Russian translation; a rule starts it, and its
  removal stops it *(bench)*.
- **WAN link watch:** idle without polling when WAN is not on a switch; with a synthetic link file,
  no restart while up, DHCP recovery on a new range with `wan6` restart and syslog line, disabled
  option and control case leaving the stale lease, PPPoE and L2TP recovery *(bench)*.
- **First boot:** `/etc/uci-defaults` is empty afterwards, the defaults are set *(bench)*; they apply once
  (marker; test with a sysupgrade that keeps settings); without
  `urngd` the time to `crng init done` and to the dropbear host keys stays short.

### On the router

- **24 hours after r4 is flashed**, a read-only look at the router. r4 is the first release with
  the newer fixes of mt76 master, the interrupt handler fix of the ralink Ethernet driver and the
  upstream DFS option of LuCI, and they were tested on the router without a long run:
  - uptime, no reboot;
  - `dmesg` and `logread`: `MAC error detected`, `MAC stop failed`, TX hangs, watchdog resets,
    disconnects for missing ACKs;
  - the interrupt rate of `eth0` and of both radios;
  - the clients of both bands and how often they reconnect;
  - `MemAvailable`;
  - WAN, `wg0` and DoH.
- **Automatic channel selection** (`package/kernel/mt76/patches/0334`, and `0339` in place of
  `0333`; `package/network/services/hostapd/patches/471`, `472`,
  the presets, `feeds-patches/luci/`,
  [RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)): checked on 2026-11-19
  with a debug and a test image (the `mac_work` trace, the fresh survey after a scan, the time
  and choice of ACS per band, 3 hours on the test image). Left, on the release:
  - the update with the settings kept: the presets are added once and the user's channels stay;
  - the two checkboxes clicked in LuCI (the bench checks them only by grep): shown only with the
    channel `auto`, and their writes of `channels` and `acs_exclude_dfs`;
  - the 5 GHz radio over days, now that `mac_work` runs beside `0328`–`0331`: `MAC error
    detected`, `MAC stop failed`, TX hangs and disconnects for missing ACKs.
- Before the first flash: the dump of all partitions. After it: the checks of
  [UPGRADING.md appendix C](UPGRADING.md#appendix-c-on-device-verification), both radios, all
  ports.
- **Calibration:** `dmesg` shows no fallback to default EEPROM data for either radio.
- **Firmware updates from LuCI** ([RESEARCH.md section 17](RESEARCH.md#17-firmware-updates-from-luci)):
  done on 2026-11-17: an update by the router itself from a test server (the image validated, the
  settings kept) and the cost of the notice with `tests/router/luci-bench.sh`. Left: after the
  first release, a router on a test build (`v25.12.5-a5v4-r*`) is offered it; the buttons of the
  page and the notice clicked in a browser (the test drove the page's calls over `/ubus`).
- **RAM:** `MemAvailable` 5 minutes after boot and after an hour with clients.
- **Kernel hardening:** a build without `SLAB_FREELIST_HARDENED` and the kernel stack protector
  against the normal one. The threat model is attacks from the WAN and from Wi-Fi clients that
  are not authorised. Both reach kernel code (frame parsing in mac80211/mt76, the network stack,
  PPPoE, WireGuard) and services that drop root (wpad runs as `network`, dnsmasq as `dnsmasq`), so
  the hardening stays by default. Only these two options sit on the forwarding path:
  `HARDENED_USERCOPY` only checks copies between programs and the kernel, `SLAB_FREELIST_RANDOM`
  only runs when a new slab page is set up, and the hardening of the programs does not touch
  forwarded packets. Turning the kernel hardening off saved 9 KiB of flash and 25 KiB of RAM in
  the test builds; on the AX3200 (aarch64, a partly different set) ~5 % CPU per Gbit/s in one
  direction and nothing in the other. Turn the two off only if the difference is clear.
- **`JUMP_LABEL`** (off in OpenWrt, supported on MIPS): static keys of the packet path (netfilter
  hooks, ingress/egress) become patched no-ops instead of a memory read per packet. A/B of the CPU
  load at the same throughput, the kernel size, stability over a day.
- **GRO off and threaded NAPI on the router** (the defaults since 2026-11-06,
  [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)): flash the image with them (the
  owner's OK), check them with the commands of
  [UPGRADING.md appendix C](UPGRADING.md#appendix-c-on-device-verification), and measure in this
  state what was not measured: the client of travelmate and a long run with the real traffic of
  the site. Then the boot with a series of reboots (the boot item below). Done on 2026-11-06: GRO
  off everywhere, WireGuard the same with GRO off on `wg0`, threaded NAPI at boot from the init
  script (the debug image `o2-dev-irq`).
- **mt76x02 delay interrupts and PCIe register reads in TX cleanup** (2026-11-05; implemented and
  tested on 2026-11-06…12, [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)):
  `delay_int` (`0326`, on by default since 2026-11-07; continue watching 5 GHz latency, MCU
  timeouts/stalls in `logread`, and the mt76x02 watchdog) and the 5 GHz TX optimizations
  (`0328`–`0331`, shipped on by default behind `mt76x02_lib` `tx_opt=0xf` / `15` after site A/B
  tests showing +10.0 % 5 GHz UDP and +6.3 % concurrent 2.4 GHz download in `S-ALL` State `F`
  — where `0332` / `tx_wb_mode=2` was also active and showed no gain of its own in `S-T3` —
  +1.7 pp TCP DL idle, 24.58 h household run with −41 % status polls and 0 hangs/timeouts in
  dmesg, and `F A F A` CSA checks with 4 switches on and 4 off finishing in 1.83–2.02 s; `0332`
  active TX write-back dropped for zero gain within spread). Still untested with `0328`–`0331` on: a **second 5 GHz client** concurrently
  active on `phy1-ap0` (hardware TX status FIFO pressure under `0331`), **`mt76x2e` TX hang
  watchdog recovery** (`tx_hang_reset` stayed 0 throughout all runs), and the **power-save burst
  trace** on a sleeping phone (ran in baseline `A` only).
- **Frames for a client in power save** (2026-11-07, found by a `kfree_skb` trace on the debug
  image).
  - **What happens.** While a client dozes, mac80211 keeps at most 64 frames per access category
    for it (`STA_MAX_TX_BUFFER`; 512 for the radio, `TOTAL_MAX_TX_BUFFER`). It drops the oldest
    beyond that, and no counter shows it: `ieee80211_tx_h_unicast_ps_buf`, seen in the trace as
    `ieee80211_tx_dequeue+0x2214`.
  - **Measured.** UDP bursts from the router to a dozing phone lost the frames of the first
    50–110 ms until the phone woke: up to about 690 frames per 1 s burst at 3,200 frames/s. The
    trace count matched the loss of each burst within a few frames.
  - **Open.** This is upstream's default. Whether real traffic hits it is unknown: TCP starts with
    about 10 segments.
  - **Next.** With the TCP tests at the site (a download after a pause, video, a speed test),
    count these drops with the same trace. Only if they matter, try a larger buffer behind a
    switch and compare. Count its RAM against the 64 MB.
- **Large losses in continuous UDP runs to a dozing phone** (2026-11-07, T2 and T4, not
  explained). Some 20 s runs from the router lost thousands of datagrams before the driver with no
  counter (8,691 and about 18,900 in T2, 2,700–3,900 in T4), in both states of the switches. The
  traced runs had no such loss. Next: the same `kfree_skb` trace over a run that loses (a weak
  phone in power save, 20 s at the full rate) to see whether it is the power-save buffer above.
- **Interrupt moderation of `eth0`** (2026-11-06, RESEARCH.md section 8): the `ralink` driver turns
  the delay interrupt of the frame engine off, the mainline `mtk_eth_soc` moderates it with net DIM
  on the MT7628. First, without a new image, `napi_defer_hard_irqs` and `gro_flush_timeout` of
  `eth0` (the kernel's own moderation); then a fixed delay in `FE_REG_DLY_INT_CFG`, then DIM ported
  from `mtk_eth_soc`. Measure the CPU per Mbit/s of a wired download and LAN → Wi-Fi with
  `labtest.sh`, and the latency of a ping under load. On 2026-11-06 the kernel's deferral and the
  delay interrupt (`ethtool -C`, in the driver since then) changed nothing for WireGuard at about
  2300 packets/s and cost 0.05–0.2 ms of ping (RESEARCH.md section 12). With the PC on the cable
  at 85–90 Mbit/s (2026-11-07) the delay interrupt at 200 µs saved about a fifth of the CPU per
  Mbit/s both ways (0.67 → 0.54 and 0.58 → 0.46 %/Mbit) with a third of the interrupts. On by
  default since 2026-11-07 (`FE_DLY_INT_DEFAULT` in the driver); perhaps 100 µs at the same load
  later.
- **Wi-Fi ↔ internet is bound by the CPU at about 65–75 Mbit/s** (2026-11-03, a phone on 5 GHz, a
  speed test, the download of another client paused). Near the router: −31…−43 dBm, VHT MCS 9 with
  2 streams both ways, 45–67 Mbit/s, CPU idle 13–26 %. In a far room: −70…−81 dBm, 60–66 Mbit/s,
  idle 8–20 %. The CPU takes about 1.5 % per Mbit/s of Wi-Fi traffic (idle 40–50 % at 30–35 Mbit/s
  of a download). Candidates: GRO (above), `JUMP_LABEL`; measure each with the same speed test.
  The speed test apps of the phone often ended with an error at this load; the router showed no
  drops, no invalid conntrack entries and no disconnects. Which phase fails is open.
- **2.4 GHz is slow to a phone near the router** (2026-11-03): at −28 dBm, HT MCS 12–13 (2 streams),
  a speed test got 8–10 Mbit/s with the CPU 75–80 % idle and the download paused. A device in power
  save on 2.4 GHz had 1802 failed and 17 629 retried frames for 26 KB of traffic, while a PC that
  does not doze had almost none. Suspect the power-save handling of `mt7603`: the stock driver or
  the fork's fixes of it. A/B with the test image without the fork's 23 mt76 patches (`0300`–`0322`,
  mt76 as in 25.12.6; built on 2026-11-03 on the build PC): the same phone near the router, speed,
  TX retries and failures per packet, the power-save device's counters; then bisect if they differ.
  The router sends UDP at 45 Mbit/s to a strong one-stream client on 2.4 GHz (2026-11-05), so the
  radio is not the limit: test the phone again with UDP from the router (`tests/router/udptest.sh`)
  and with TCP, awake and in power save. On 2026-11-06 the same phone at −65 dBm (MCS 15, 2
  streams, screen off) took UDP from the router at 26–37 Mbit/s with 0.01–0.04 retries per frame
  and no failed frame, and TCP through the internet at up to 45 Mbit/s down and 86 up: not
  reproduced there. By day (09:30–10:20, the phone perhaps moved and in use) it did show:
  downloads of 3–13 Mbit/s with 0.5–1.9 retries per frame and hundreds of failed frames, the CPU
  mostly idle, while at night, with the phone asleep, it was fast. The phone streams audio to
  Bluetooth headphones almost all the time (the owner): Bluetooth takes the phone's 2.4 GHz radio
  from Wi-Fi, which explains slow downloads with fast uploads, and 5 GHz fast. Left, to close it:
  a download with the headphones playing and one without, the phone at the same place (someone at
  the site). If that confirms it, the router has nothing to fix, and the A/B without the fork's
  mt76 patches is not needed.
- **mt7603 dynamic sensitivity** (the own fix; on 2026-11-05 seen moving −100…−82 dBm on a busy
  channel and back to 0, near the weakest client's RSSI − 15 dB; the A/B below is left): the debug
  image; `Sensitivity:` in
  `/sys/kernel/debug/ieee80211/phy0/mt76/radio` leaves 0 on a busy channel and never goes above the
  weakest client's RSSI − 15 dB; A/B of the channel busy time and of ping loss to the clients, as
  for the MT7622 in openwrt-ax3200. **Done on 2026-11-28** (RESEARCH.md section 12): while the
  threshold worked, the channel was busy a third less, at 0.14–0.25 points more retries to the
  weakest client (about the spread); submitted as
  [openwrt/mt76#1198](https://github.com/openwrt/mt76/pull/1198).
- **Open mt7603 changes of openwrt/mt76, taken on 2026-11-06** (`0324` PR #941, `0325` PR #1136):
  RSSI from RCPI instead of IBRssi, which swings 15–20 dB near the router with the gain of the LNA;
  the two clients read steady values (RESEARCH.md section 12). Left: the dynamic sensitivity of the
  build over a day with `dbglog.sh`, since it follows the weakest client's RSSI; PR #941 (EDCA after
  a change of the slot time) has no measurements, upstream or here.
- **mt76x2 gain control** (`ed62359`): the station RSSI average that the AGC uses is no longer the
  −75 dBm fallback.
- **Range and stability of Wi-Fi:** `iwinfo <dev> txpowerlist` and the RSSI at a distance with PA and
  with RU; 24 hours with phones in power save; long downloads and pings after idle periods on
  2.4 GHz.
- **WPA3:** the time of an SAE handshake (`logread`, a client connecting to the 5 GHz access
  point) and the CPU load while clients connect; a device with WPA2 only and a phone with WPA3 on
  the mixed 5 GHz network. On 2026-11-06 a phone moved by the router from 2.4 GHz to the 5 GHz
  network (SAE only) at −82 dBm completed SAE, the 4-way handshake and DHCP within 1–2 s, with no
  CPU to speak of. Forced moves of a phone with its screen off measure Android's scans (every
  ~3.5 min) and its blocklist after a ban, not the router: repeat `tests/router/bandswitch.sh` with
  the screen kept on.
- **The flash clock checked at boot** (patch 951, 2026-11-06, [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)):
  both branches checked on the router with the debug image (96.7 MHz rejected, 64.4 MHz taken,
  reads equal to those at 48.3 MHz); the release image of 2026-11-06 took 64.4 MHz as well. Left:
  its boot measured as in the boot investigation; reports of other units (JEDEC ID and SFDP CRC-32
  from `dmesg | grep spi-nor`) to learn which chips pass.
- **WISP with the second router:** throughput in both directions (in 2019 the C50 v4 as a 5 GHz
  client uploaded at 0.2–2 Mbit/s, [RESEARCH.md section 16](RESEARCH.md#16-the-openwrt-forum)); the
  upstream switched off and on (travelmate).
- **WireGuard and AmneziaWG:** throughput with the router as a client of a VPS and as a full tunnel
  for the LAN, AmneziaWG with and without obfuscation; no DNS leak in the full tunnel. WireGuard in
  states A and U done on 2026-11-06 with the router's own iperf3 (A 27.7 up / 23.1 down, U 29.8 /
  24.7 Mbit/s); AmneziaWG on a release image, since the debug image leaves it out.
- **L2TP on the WAN:** check against a real ISP LNS (a user's report — throughput, reconnects,
  PPPoL2TP kernel forwarding and flow offloading).
- **WAN link watch** ([RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)): checked on
  2026-11-19 with the WAN port turned off from the router for 60 s; a real cable re-plug at the
  site is still untested.
- **Boot time** ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)): the boot is bound by
  reading the flash, and odhcpd adds about 30 MiB of reads while the radios are set up. Candidates,
  each to be measured with the same reboots (`/proc/diskstats` of `mtdblock4`, WAN and AP times):
  - (these two also bound the CPU that memory pressure costs at run time: the page cache then re-reads
    the programs from the flash, [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router), the
    debug image)
  - the SPI flash at 64.4 MHz (the GD25Q64 of the test unit, after a check at boot) or 48.3 MHz
    (other chips) instead of 9.67 MHz: in the device tree since 2026-11-05, by chip since
    2026-11-06 ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)); the boot times of
    the release image with it are still to be measured, by the same reboots;
  - smaller squashfs blocks (`CONFIG_TARGET_SQUASHFS_BLOCK_SIZE` 256 instead of 1024 KiB): less
    read per page fault, a larger image (measure);
  - odhcpd started after the radios are up, e.g. a delayed trigger on the LAN (IPv6 in the LAN
    then comes a minute later);
  - netifd: a longer timeout of the Wi-Fi setup scripts (30 s now), so that a slow setup is not
    killed and started again (also a candidate for upstream);
  - https-dns-proxy: keep the DoH servers of dnsmasq at a shutdown, so that the next boot does not
    send DNS to the ISP until the proxies run (also a candidate for upstream);
  - why hostapd waits up to 47 s in `COUNTRY_UPDATE`.
- **The WAN MAC address override in LuCI** (2026-11-06, [RESEARCH.md section 15](RESEARCH.md#15-the-4pda-thread)):
  on 4pda it did not take effect on OpenWrt 19.07 for some users. Set it in LuCI on `wan`, check the
  address on `eth0.2` and the DHCP request of the WAN (`tcpdump` of the debug image), after a reboot too.
- **Installation from the stock firmware** as section A of the README describes (the 4pda recovery file with
  OpenWrt 19.07, then `sysupgrade -n` to this build; [RESEARCH.md section 1](RESEARCH.md#1-hardware-flash-layout-and-installation)),
  and with an own `tp_recovery.bin` from the spoiler there, when there is physical access. Once the own file
  works, remove the warning of the spoiler.

## Open decisions

- **A ready `tp_recovery.bin` for the stock firmware** (2026-11-18). The README sends users to the 4pda file
  with OpenWrt 19.07, a build of unknown origin, and then to `sysupgrade -n`. The alternative is an own
  file with this build in every release: one step, no 4pda. It needs TP-Link's second bootloader, which
  OpenWrt does not distribute; the release workflow would take it from TP-Link's firmware and check its
  hash. Needs the owner's decision and a TFTP test with physical access.

## Space reserve

What can go when the flash runs short, measured against the packages step
([RESEARCH.md section 2](RESEARCH.md#2-size-of-the-programs)); each still needs the owner's approval
then.

- **libcurl without TLS** (`LIBCURL_NOSSL`, 2026-11-02 kept with TLS): travelmate keeps its captive
  portal check over HTTP, but cannot log in to captive portals over HTTPS. It would also end DoH
  and, since 2026-11-17, the firmware updates from LuCI, which need HTTPS. Alone −18 KiB of
  `root.squashfs`, since `wpad-basic-mbedtls` keeps `mbedtls`; together with `wpad-basic` (no
  WPA3) −265 KiB (248 + 17, measured on 2026-11-01 and 2026-11-02).
- **PIE of the network-facing daemons off** (`PKG_ASLR_PIE_NONE`, 2026-11-02 kept on): −104 KiB of
  `root.squashfs` and about 320 KB of RAM; the code of wpad, dnsmasq, pppd, dropbear, uhttpd, rpcd,
  ubus and procd then always loads at the same address
  ([RESEARCH.md section 9](RESEARCH.md#9-kernel-hardening)).
- **busybox tools for diagnostics:** `ifconfig`, `netstat`, `nslookup`, `traceroute`, `top`,
  `time`, `nc`, `less`, about 17 KiB together.

## To submit upstream

Fixes of this fork that matter beyond this router. The agent prepares each one on its own branch
from the upstream branch, the owner reviews, signs off and submits it
([AGENTS.md](AGENTS.md#upstream-contributions): real name, `Assisted-by: LLM`, the AI assistance
disclosed in the PR, OpenWrt's `check_formalities.sh` before submitting). Once one is submitted,
the table in AGENTS.md gets the link and the item leaves this list; what is left here are
candidates.

- **luci-mod-network: a field for the channels of automatic selection** → openwrt/luci (a
  candidate). The checkbox of channels 12–13 (`feeds-patches/luci/0002`) only toggles `channels`
  between `1-13` and `1-11`: too narrow for upstream. A general field for the `channels` list of
  `auto`, with validation of the input, would make it a special case.
  [openwrt/luci#6810](https://github.com/openwrt/luci/pull/6810) (2024) tried such a field. The
  maintainers asked first what it brings, then for validation, and discussed whether `channels`
  matters also outside `auto` (the fallback channels after a radar); it was closed. A new PR has
  to answer those points: new code, a test in a browser, and a discussion on when to show it.

## When upstream merges

Each patch the fork carries gets an item here: what it waits for, and when to drop it.

- **The mt7603 sensitivity fix** (`package/kernel/mt76/patches/0322-*.patch`), submitted as
  [openwrt/mt76#1198](https://github.com/openwrt/mt76/pull/1198): drop it once the mt76 of the
  build has it.
- **WAN isolation of `rt3050-esw`** (`target/linux/ramips/files/drivers/net/ethernet/ralink/esw_rt3050.c`,
  checked on the router on 2026-11-03): no own pull request. In openwrt/openwrt#25123 (commented on
  2026-11-23) the answer was that the DSA driver of the MT7628 switch, accepted in Linux, removes the
  leak. Drop the change once the driver of a release keeps the WAN port isolated until it is configured,
  with this fix or another one.
- **https-dns-proxy: the backup of an empty dnsmasq server list** (`feeds-patches/packages/0001-*.patch`):
  the fix is waiting in [mossdef-org/https-dns-proxy#13](https://github.com/mossdef-org/https-dns-proxy/pull/13)
  (our openwrt/packages#31416 was closed in its favour); drop it once the feed of the build tests
  that the backup exists.
- **The open pull requests of openwrt/mt76** (`0324` #941, `0325` #1136, taken on
  2026-11-06): drop each one when mt76 has it, or adapt it to the version that is merged.
- **The 22 mt76 commits** (`0300`–`0321`): drop each one that the mt76 of a new OpenWrt release contains
  ([UPGRADING.md section 2.2](UPGRADING.md#22-merge-the-new-tag)).
- **The 5 GHz TX optimizations** (`0328`–`0331`, submitted as openwrt/mt76#1193 and #1194 without
  `tx_opt`): drop each one when the mt76 of the build has it, or adapt the remaining patches and
  `tx_opt` bits around what was merged.
- **ACS driver fixes** (`0334`): drop it when `mt76_sw_scan()` resets the operating channel's
  survey (openwrt/mt76#1191).
- **hostapd ACS patches** (`471`, `472`): drop `471` together with `470` when the build moves to a
  hostapd without `470` (main dropped it in `4fccf6885a`). ACS on these radios then ranks channels
  by the count of networks, since their surveys have no noise floor: check the presets of
  automatic channel selection again then. Keep `472` (`acs_scan_duration` + `duration_advisory`)
  local and recheck `driver.h`, `driver_nl80211_scan.c`, and `wpa_supplicant/scan.c` on hostapd
  updates.
- **LuCI auto-channel patches** (`feeds-patches/luci/`): `0001` is the upstream commit `0ffd555907`
  of `openwrt-25.12` ([openwrt/luci#9295](https://github.com/openwrt/luci/pull/9295), "Exclude DFS
  channels", since 2026-11-26 in place of the inverted checkbox of the build): drop it once the
  LuCI feed of the build is at or past that commit. `0002` (channels 12–13, `retain`, Russian
  strings) stays.
- **xl2tpd built as C17** (`feeds-patches/packages/0002-*.patch`): drop it once the packages feed of
  the build has xl2tpd 1.3.19 or newer (master has 1.3.20 since openwrt/packages#31377;
  `openwrt-25.12` does not).
- **The delay interrupt of the frame engine** (`mtk_eth_soc.c`, `mtk_eth_soc.h`, `ethtool.c` of
  `target/linux/ramips/files/drivers/net/ethernet/ralink/`), submitted as
  [openwrt/openwrt#26995](https://github.com/openwrt/openwrt/pull/26995): drop the change once the
  driver of a release has it. The upstream version differs: it is off by default, with the DT
  properties `mediatek,{rx,tx}-delay-{us,frames}`; the Archer C50 v4 opts in in its DTS, in a
  separate commit; the value is kept over a DMA reset; and it has extack messages. The interrupt
  handler fix is the same in both. Take that one if 25.12 gets a backport first.
- **GCC 15.3.0** (five commits of OpenWrt main: 15.3.0 and, since 2026-12-03, two fixes of its ext-dce pass;
  [UPGRADING.md section 1.1](UPGRADING.md#11-this-builds-commits)): drop them once the series builds by default a
  GCC that has the fixes (15.3.0 with patches `001` and `004`, or 15.4.0).
- **The ppp, pppoe and flowtable backports** (`target/linux/ramips/patches-6.12/979`–`987`,
  [UPGRADING.md 1.3](UPGRADING.md#13-patches-shared-with-openwrt-ax3200)): each patch names its upstream
  commit; drop it on a kernel that has that commit, and `984` together with `650` on `55a5d8fca836`.
- **The netifd backport** (`package/network/config/netifd/patches/0001`–`0006`): openwrt-ax3200
  submits it to `openwrt-25.12`; drop the six patches when the netifd of the build has the commits
  (`1595cd7b25` first) and check a PPPoE sysupgrade on the bench.
- **The two hostapd fixes** (`hostapd/patches/923`, `src/src/ap/ucode.c`, both of OpenWrt main and not
  in `openwrt-25.12`): drop each when the hostapd of the build has it; `923` also leaves with the
  next tag that carries `e8e130a85f50`.
- **wifi-scripts: no `acs_exclude_dfs` at 160 and 320 MHz** (`files-ucode/.../hostapd.uc`, a fix of
  openwrt-ax3200): drop it when wifi-scripts has it. It changes nothing at 80 MHz.
- **https-dns-proxy 2026.10.19** (`feeds-patches/packages/0004-*.patch`): drop it once the packages
  feed of the build has 2026.10.19 or newer; check the WAN outage on the QEMU bench.
- **https-dns-proxy keeps the DoH servers across a reboot** (`feeds-patches/packages/0005-*.patch`,
  from openwrt-ax3200, submitted by it as
  [mossdef-org/https-dns-proxy#16](https://github.com/mossdef-org/https-dns-proxy/pull/16)): drop it once
  the feed of the build has the fix. Check on the router that no lookup reaches the ISP's DNS after a reboot.
- **The busybox fixes** (`package/utils/busybox/patches/010`–`017`, `101`, from OpenWrt main `7685ee42dc`
  for 1.38.0; `014` and `015` adapted to 1.37.0): drop them when the busybox of the build has them
  (1.38.0 with these patches, or a backport to `openwrt-25.12`), and refresh `201` and `530` again.
- **ppp 2.5.5 and the two ppp fixes** (`package/network/services/ppp/`, from OpenWrt main and not in
  `openwrt-25.12`): check the next tag for 2.5.5, `d6934586b6` (`reqprefix`/`ip6table` quoting) and
  the `<iface>_6` fix, and drop what it has.
- **WAN link watch** (`files/etc/init.d/a5v4-wan-watch`, `files/usr/libexec/a5v4-wan-watch`,
  [RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)): drop the service when OpenWrt moves
  `mt76x8` to DSA (mainline `drivers/net/dsa/mt7628.c`), which gives each switch port its own
  netdev and carrier.

## Deferred

Postponed by the owner on 2026-11-07, with PPPoE on the router (the bench covers it):

- **mt7603 hangs when the 2.4 GHz radio is reconfigured under load** (the deadlock fix is
  `0342`, the upstream `4cc2907f`; `0323` before 2026-11-29) (seen on 2026-11-03, a serious
  bug): `htmode` HT20 → HT40 and `wifi up radio0` while a download with many TCP flows kept the
  channel 88 % busy. At the teardown of `phy0-ap0` the firmware did not answer `MCU message 08`
  (`MCU_EXT_CMD_CHANNEL_SWITCH`),
  hostapd stayed in `D` in `sendmsg` with `iw` and the `ipv6_addrconf` kworker behind it, the
  2.4 GHz network was gone (5 GHz and wired kept forwarding), and only a reboot brought it back.
  With the download paused the same `wifi up radio0` passed twice (HT40, HT40 with `noscan`), and
  so did the switch back HT40 → HT20 under load (26 Mbit/s): load seems needed, but does not always
  cause it. Find out how often it happens (repeated switches under load, both directions), whether
  other changes do it (channel, TX power, `wifi reload`), whether the 22 backported commits or the
  sensitivity fix play a part (an image without them), and what holds the locks: a dev build with
  `KALLSYMS` and debugfs
  (`/proc/<pid>/stack`, `echo w > /proc/sysrq-trigger`). Then a fix or a report to openwrt/mt76.
  On the debug image (2026-11-05, `tests/router/hangload.sh`): 27 switches, 15 idle and 12 under a
  UDP stream of 20–45 Mbit/s, without a hang. Left: TCP with many flows to a client and
  the release kernel. On 2026-11-06 one switch under a phone's TCP download (42 Mbit/s, 4 flows)
  passed (`tests/router/hangtcp.sh`), but the phone's iperf3 does not survive the reconnect, so
  the TCP case needs a client that keeps its flows, e.g. a PC with a torrent. **A likely cause,
  found on 2026-11-06:** when a channel switch fails (the MCU timeout of message 08),
  `mt7603_set_channel()` calls `mt7603_mac_work()` directly, which takes `dev->mutex` that
  `mt76_set_channel()` already holds: the driver deadlocks, as seen here (hostapd in `D`).
  openwrt/mt76 PR #1166 (a draft, MT7628 on a TL-MR3420 v5) queues the work instead; our mt76
  has the same code. Taken as `0323` (2026-11-06), replaced by the upstream `4cc2907f` (`0342`)
  on 2026-11-29; the MCU timeout itself stays, but the watchdog
  can then recover. Repeat `hangtcp.sh` with a client that keeps its flows. The OpenWrt forum reports 2.4 GHz stopping under heavy traffic until a reboot on
  21.02 and 22.03, without a reconfiguration ([RESEARCH.md section 16](RESEARCH.md#16-the-openwrt-forum)).
- **A DFS channel on 5 GHz** (e.g. 52 or 100): the access point starts after the channel check;
  on 19.07 only 36–48 and 149–165 worked ([RESEARCH.md section 16](RESEARCH.md#16-the-openwrt-forum)).
  Channel 52 of the test router does not count: the first-boot country `PA` gives it no DFS flag
  (no CAC, no radar detection; RESEARCH.md section 12). Set a country whose rules need one (an ETSI country:
  DFS on 52–64 and 100–140, often 20 dBm on both bands instead of the 22 the radios run at) and
  measure: the 60 s CAC at each start, the CPU of the radar detector (a GP timer interrupt every
  10.24 ms), false detections over a day, and the clients after a switch (the test phone does not
  follow a CSA: dropped for missing ACKs 7–8 s after each switch, back after 17–138 s).
- **LTO.** −5 KiB without MIPS16, breaks shared libraries with it. Not worth it.
- **SQM.** Not required. If a slow link with bufferbloat needs it, measure CAKE with software flow
  offloading at 50–100 Mbit/s first.
- **zram.** The first build has no swap, like the official image: `KERNEL_SWAP` is off for
  `small_flash` targets (`config/Config-kernel.in`), so the official `zram-swap` would not even
  start on this router. zram costs the swap code of the kernel (`KERNEL_SWAP`), zram, zsmalloc and
  a compressor, in flash and RAM, plus CPU. It only helps under memory pressure: without swap the
  kernel then drops the page cache of squashfs and decompresses it from flash again.
  - Measure the kernel with `SWAP` + `ZRAM` against the one without.
  - Measure `MemAvailable` and `vmstat` (`pgmajfault`, `pswpin`) in a peak scenario (LuCI pages,
    a travelmate scan, a WireGuard tunnel, ~2000 conntrack entries, an image for sysupgrade in
    `/tmp`), in QEMU with `-m 64` and on the router.
  - Leave zram out if `MemAvailable` stays at about 16 MB or more at the peak without bursts of
    major faults; otherwise add it with the compressor that costs less CPU (lz4 or lzo-rle).
- **IPTV** (left out on 2026-11-06, [RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)):
  `igmpproxy`, `udpxy` with `luci-app-udpxy` and the multicast routing of the kernel come back if
  users ask for them; they cost 64 KiB of the image (41 KiB of `root.squashfs`, 16 KiB of
  the kernel in flash) and 55 KiB of kernel RAM. The bench still has their checks.
- **Beamforming on the MT7612E.** The chip supports it, the mt76x2 driver does not implement it.
  A project of its own without documentation; not planned.

## Next releases

- **openwrt-ax3200** ([UPGRADING.md appendix D](UPGRADING.md#appendix-d-changes-of-openwrt-ax3200)): checked up to
  `8661c087b1` (2026-11-23, 2026-11-29); what fits this router is taken.
- **One firmware update mechanism with openwrt-ax3200** (the owner, 2026-11-29). `luci-app-fwupdate`
  started from the same design in both builds and has drifted apart (compared on 2026-11-29):
  - **Fetching:** here it runs on `curl` (`--max-time`, `--speed-limit`); there it runs on
    `uclient-fetch` with a watchdog subshell for the deadline (`e664f5dd4e`).
  - **Packages:** openwrt-ax3200 also reinstalls packages after an update
    (`fwupdate-packages`, `uci-defaults/90-fwupdate-packages`, `keep.d`).
  - **The rest:** every other file of the package differs too: the views, the rpcd plugin, the
    daemon, the init script and the translations.

  Bring both to one code base, so that a fix needs doing once. Choose the fetcher by its cost in
  this image (`curl` is here anyway for travelmate), keep what this router lacks (no package
  manager) out by configuration, and check the update path on the FWU stand and on the router.
- **The PPPoE session at sysupgrade** (found in openwrt-ax3200 on 2026-11-16; the same code here): netifd
  killed its pppd with `SIGKILL` before it sent PADT, so an ISP with one session per login may refuse the
  login after the reboot. The build now carries the fix: the six netifd commits of 2026-10 backported as
  `package/network/config/netifd/patches/0001`–`0006` ([UPGRADING.md 1.3](UPGRADING.md#13-patches-shared-with-openwrt-ax3200)).
  openwrt-ax3200 submits the backport to `openwrt-25.12` (decided 2026-11-28). Drop the patches when the
  netifd of the build has the six commits (`1595cd7b25` first) and check a PPPoE `sysupgrade` on the bench;
  until then the bench checks the PADT on `/etc/init.d/network stop`.
- **25.12.7 (Linux 6.12.113 or newer; `openwrt-25.12` has 6.12.120 since 2026-12-05).** Merge the tag
  ([UPGRADING.md section 2](UPGRADING.md#2-minor-release-eg-25126--25127)).
  Drop the fourteen cherry-picks taken ahead of 25.12.7 (`ca-certificates` `4a686570eb`, `musl`
  `1684a761a3`, `dnsmasq` `514fad5218`, `11548fa6eb` and `dfee17e0a4`, `libubox` `6c57f7cd04`, `uhttpd` `5c334c12e2` and
  `d4cb702258`, `wifi-scripts` `29bc851e50`, `4522c07608`, `e46e210884`, `2ab43560b1` and `a5349c0234`, `mbedtls` `fed79f986e`) and kernel patch
  `977` (Linux 6.12.113 already has them). Kernel patch `978`
  (`pskb_expand_head()`, net-next `c7d8bc3dd511`) stays until the kernel takes it. This build does not use the official kmods, so the kernel version does not have to match a
  release; still, merge release tags, and cherry-pick single fixes of `openwrt-25.12` in between.
  Check the mt76 patches against the new release and the size budget.
  It also brings ucode of Git HEAD 2026-07-09 with backports (nl80211, ubus) and, with 6.12.114–116, two flowtable fixes
  ("avoid num_encaps underflow on bridge VLAN untag", "drop existing skb dst before skb_dst_set_noref()"): the bench's
  offload checks, then the update page (its rpcd plugin is ucode), LuCI and Wi-Fi on the router.
  Check the new tag for what this build took ahead of it: ppp 2.5.5 with the quoting and `<iface>_6`
  fixes (main `dd72c4c198`, `d6934586b6`; not in `openwrt-25.12` on 2026-11-29), hostapd `923`
  (main `e8e130a85f50`) and the `set_bss_order()` fix (main PR #26635; in `openwrt-25.12` since 2026-12-06,
  `3c6af93e2b`), and wifi-scripts' `acs_exclude_dfs` at 160/320 MHz. Kernel patch `981` (`e7b01bc0202a`) is in
  `openwrt-25.12` as `625-v7.4-pppoe-wait-for-rcu-readers-before-reusing-a-socket.patch` since 2026-12-05 (`b945499b4f`):
  drop `981`, and check `984`, since that commit also moved three hunks of `650`. The busybox fixes stay (25.12 keeps
  1.37.0 without them). Drop what it has; the netifd backport stays until
  `openwrt-25.12` has it ([When upstream merges](#when-upstream-merges)).
- **DHCP does not announce the NTP server of the router** (found on the router on 2026-12-01).
  `99-a5v4-defaults` turns the LAN NTP server on (`system.ntp.enable_server='1'`), but OpenWrt's
  dnsmasq does not send DHCP option 42 by itself, so no client learns of the server. Add
  `dhcp.lan.dhcp_option='42,0.0.0.0'` (dnsmasq puts the router's address for `0.0.0.0`) with a marker
  of its own (`a5v4.defaults.ntp_dhcp`), so that configurations of earlier releases get it too, and
  not when the list already has an option 42 (the test router has it, set by hand on 2026-12-01).
  dnsmasq sends the option only to clients that ask for it: Linux clients do, Android, iOS and
  Windows do not and keep their own servers. No cost in flash or RAM. On the bench: option 42 in
  the reply to a client that asks for it (`udhcpc -O ntpsrv`) and an NTP answer from the LAN address
  of the router. Then the NTP lines of both READMEs and the `99-a5v4-defaults` row of [UPGRADING.md 1.1](UPGRADING.md#11-this-builds-commits).
