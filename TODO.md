# TODO

Open work on this fork: the plan of the first release, what has to be checked and measured,
decisions still open, patches to drop once upstream has the fix, and candidates that were looked
at but deferred. The status of what was submitted upstream is in the table at the end of
[AGENTS.md](AGENTS.md#upstream-contributions); the measurements are in [RESEARCH.md](RESEARCH.md).
Remove an item when it is done, and list the files of a change in
[UPGRADING.md](UPGRADING.md#11-this-builds-commits).

## First release

The plan decided on 2026-11-01. In this order; every step records its size cost
(image, `root.squashfs`, kernel in flash and RAM) in its commit. Done
([UPGRADING.md section 1.1](UPGRADING.md#11-this-builds-commits) lists the files):

- the build infrastructure (`build.sh`, the build container, the reference seed, the QEMU bench) and
  GCC 15.3.0;
- the trimmed kernel: `-O2`, no `ALL_KMODS`, the permanent modules built in, the approved options
  off, `TRIM_UNUSED_KSYMS` ([RESEARCH.md section 3](RESEARCH.md#3-size-of-the-kernel));
- IPv6 in the kernel and the programs, without the patches of option A (taken back on 2026-11-03,
  [RESEARCH.md section 4](RESEARCH.md#4-ipv6));
- the approved packages: LuCI in Russian, WireGuard and AmneziaWG (modules loaded with a tunnel,
  [RESEARCH.md section 13](RESEARCH.md#13-vpn-wireguard-and-amneziawg)), DoH with `https-dns-proxy` as in
  openwrt-ax3200 ([RESEARCH.md section 14](RESEARCH.md#14-encrypted-dns-doh)), travelmate,
  without apk, the HTTPS client and `urngd` ([RESEARCH.md section 2](RESEARCH.md#2-size-of-the-programs));
  IPTV (`igmpproxy`, `udpxy`) and multicast routing left out on 2026-11-06
  ([RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv));
- 22 fixes of mt76 master and the own fix of the mt7603 dynamic sensitivity
  ([RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master));
- Wi-Fi on at the first boot: country PA, 2.4 GHz `HT20` on channel 1, 5 GHz `VHT80` on channel 36,
  WPA2 with the password `12345678` of the seed (the README must warn about it).
- the first-boot defaults (`files/etc/uci-defaults/99-a5v4-defaults`): flow offloading, the WAN zone
  and the global defaults dropping instead of rejecting (as in openwrt-ax3200: only a policy still at
  the stock `REJECT`; ping from the WAN is still answered), the NTP server.
- busybox without `brctl`, `mkswap`, `swapon`, `swapoff` and `taskset`; `build.sh` rebuilds busybox
  when the image has links of applets it no longer has.
- WPA3 (`wpad-basic-mbedtls`): 5 GHz WPA2/WPA3 mixed mode by default, 2.4 GHz WPA2; `drop_invalid`
  and SSH only on the LAN in the first-boot defaults (as in openwrt-ax3200). Seccomp stays off, PIE
  stays on (2026-11-02).
- The programs with `-O2 -pipe -mno-branch-likely -march=24kec -mtune=24kec`, no MIPS16 ([RESEARCH.md section 5](RESEARCH.md#5-compiler-and-flags)):
  chosen over OpenWrt's `-Os` with MIPS16 after the router test (2026-11-03), and since 2026-11-18
  the only flags of `build.sh` (the `hybrid` profile and `--profile` are gone). No LTO.
- The flowtable hotplug script of openwrt-ax3200 (`20-firewall-wifi`) is not needed: with software
  offloading the flowtable holds `br-lan`, not the Wi-Fi interfaces
  ([RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)).
- GRO off and threaded NAPI on `eth0` (decided on 2026-11-06,
  [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)): GRO off on every network device by
  the kernel (`target/linux/generic/hack-6.12/601-…`), threaded NAPI from
  `files/etc/init.d/a5v4-threaded-napi`; the QEMU bench checks both.
- 5 GHz TX cleanup and status polling optimizations (`package/kernel/mt76/patches/0328`–`0331`,
  `tx_opt=15` by default on `mt76x02_lib`, decided on 2026-11-11 after site A/B, 24 h run, and CSA
  checks, [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)); QEMU bench checks
  `tx_opt=15`.
- Firmware updates from LuCI (`luci-app-fwupdate`, decided on 2026-11-17,
  [RESEARCH.md section 17](RESEARCH.md#17-firmware-updates-from-luci)): the check of the GitHub
  releases, the notice on the Overview page and the update with one button, with the release
  information that `build.sh` writes and the release workflow publishes.
- WAN link watch (`files/etc/init.d/a5v4-wan-watch`, `files/usr/libexec/a5v4-wan-watch`, decided on
  2026-11-19, [RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)): polls the WAN switch port
  every 15 s and restarts the WAN interfaces when link returns after an outage; on by default, off
  with `a5v4.network.wan_watch='0'`; checked in the QEMU bench and on the router (2026-11-19: a boot,
  a network reload and the WAN port off for 60 s).
- watchcat with its LuCI page in Russian (2026-11-19, [RESEARCH.md section 10](RESEARCH.md#10-what-the-image-leaves-out)):
  off until a rule is added, through an empty `/etc/config/watchcat`.

1. **The router.** A full dump of all partitions before the first flash (`radio` and `rom` are
    unique to the unit), then `sysupgrade` (`-f` with a configuration tested in QEMU keeps the
    remote access), then the checks below.
2. **Release.**
    - `README.md` and `README.ru.md` are written (2026-11-17). At the release:
      - section A (2026-11-18) goes through the 4pda recovery file with OpenWrt 19.07, the way the
        owner checked, and then this build as in section B; the recipe of an own file with this
        build follows under a spoiler. Repeat both when there is physical access
        ([On the router](#on-the-router));
      - check the WAN MAC override that the README describes ([On the router](#on-the-router));
      - check the numbers and the LuCI paths against the released image.
    - The release workflow is written (`.github/workflows/build-a5v4.yml`, 2026-11-17): the build
      in the container, `sha256sums`, `release.json` for the update check, attestation
      ([BUILDING.md](BUILDING.md#github-actions)). The owner's steps on GitHub are left (the
      repository is public, and `a5v4-25.12` is its default branch already):
      - push `a5v4-25.12`;
      - enable Actions (off in the repository now);
      - disable the OpenWrt CI workflows that came with the tree (`kernel.yml`, `packages.yml`,
        `toolchain.yml`, `github-release.yml`, …), before anything triggers them;
      - run the workflow for the tag `v25.12.6-a5v4-r1` (the default; release immutability on in
        the repository settings).
    - A draft of the post for the 4pda thread (BBCode, in Russian).

## Checks and measurements

Record the setup, the numbers and the decision of each in [RESEARCH.md](RESEARCH.md).

### Build and QEMU

`tests/qemu/bench.sh` automates the checks marked *(bench)*; extend it when a step adds what it
needs (travelmate tests with the WISP step). The image
never exceeds 7616 KiB; the reference build matched the official image (RESEARCH.md, *Method and
sources*).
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

- **Automatic channel selection** (`package/kernel/mt76/patches/0333`, `0334`;
  `package/network/services/hostapd/patches/471`, `472`,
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
  for the MT7622 in openwrt-ax3200. Then submit the fix to openwrt/mt76.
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

- **sysupgrade leaves the PPPoE session open at the ISP** (found in openwrt-ax3200 on 2026-11-16; the same code here).
  - **The cause.** `stage2` does not stop `network` on devices with more than 32 MB of RAM (this router has 64 MB), so
    nothing runs `ifdown`. `kill_remaining TERM` then reaches netifd, and netifd kills its pppd with `SIGKILL`
    (`netifd_kill_processes()`) before pppd sends its Terminate-Request and PADT. The update page installs through the
    same `sysupgrade`.
  - **The effect.** An ISP with one session per login may refuse the login after the reboot (`AUTH_TOPEER_FAILED`)
    until its own timeout closes the old session. On a lab server the AX3200 sent no PADT, and its new PADI came 52 s
    later, while the server still held the old session; a `reboot` sends both within 0.075 s (`ifdown -a`).
  - **The fix to try.** In `stage2`, bring the PPP interfaces down before `kill_remaining`. Check it on the bench with a
    real `sysupgrade` and a session up, then submit it to OpenWrt: it is an upstream bug. Needs the owner's decision
    (a change of `base-files`).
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
the table in AGENTS.md gets the link.

- **ramips: rt3050-esw: keep the WAN port disabled until it is configured** → openwrt/openwrt
  (main, then a `[25.12]` backport). The empty configuration of the switch at probe and reset
  bridges the WAN port to the LAN until userspace applies the VLANs, so a LAN client can get a
  lease from the ISP after a reboot ([RESEARCH.md section 1](RESEARCH.md#1-hardware-flash-layout-and-installation)).
  **Ready:** checked on the router on 2026-11-03 (the WAN port comes up only after preinit, no ISP
  lease on the LAN). **Comment first:** openwrt/openwrt#25123 (open since 2026-09-10, Cudy TR1200
  v1) reports the same leak, and a reviewer proposed another fix there: the LAN and WAN VLANs set
  from `mediatek,portmap` at probe (kroks-free/openwrt `875b64b3ff`), which the PR author tested;
  on 2026-09-28 the author asked who submits it, with no answer since. Describe the C50 v4 case and
  this fix there as an alternative before a pull request of our own. Before a PR: compare
  `esw_rt3050.c` of main, and say which boards the change touches (those with `mediatek,portmap`).
- **https-dns-proxy: keep the backup of an empty dnsmasq server list** → openwrt/packages
  (`net/https-dns-proxy`, maintainer Stan Grishin). After stopping or disabling DoH, the proxy
  addresses stayed among the servers of dnsmasq
  ([RESEARCH.md section 14](RESEARCH.md#14-encrypted-dns-doh)). Submitted on 2026-11-23 as
  [openwrt/packages#31416](https://github.com/openwrt/packages/pull/31416) and **closed on
  2026-11-26** in favour of [mossdef-org/https-dns-proxy#13](https://github.com/mossdef-org/https-dns-proxy/pull/13),
  the same fix with a test in the package's own upstream repository (opened on 2026-11-20; the
  maintainer pointed to it). Our test report is there.
- **luci-mod-network: a DFS checkbox for automatic channel selection** → openwrt/luci. Only the
  `acs_exclude_dfs` part of `feeds-patches/luci/0001-*.patch`, without translations (LuCI takes
  them through Weblate); the checkbox of channels 12–13 stays in the build. openwrt/luci#5242
  (2021–2023) added the same option and was closed because the field could not be shown only for
  5 GHz with `auto`; `depends` on `_freq` (`/,5g,auto$/`) does that, checked in a browser on the
  router on 2026-11-20 ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)).
  **Submitted** on 2026-11-23 as [openwrt/luci#9295](https://github.com/openwrt/luci/pull/9295):
  a plain "Exclude DFS channels" flag (`acs_exclude_dfs '1'` when ticked), unlike the inverted
  checkbox of the build, checked in a browser on the router with LuCI of 25.12. **Merged** into
  master on 2026-11-23 (`8cbf099781`) and cherry-picked to `openwrt-25.12` on 2026-11-26
  (`0ffd555907`).
- **xl2tpd: update to 1.3.20**: done by others in
  [openwrt/packages#31377](https://github.com/openwrt/packages/pull/31377) (master, merged on
  2026-11-21). 1.3.18 does not build with GCC 15, and xl2tpd fixed that in 1.3.19. `openwrt-25.12`
  keeps 1.3.18, since its default compiler is GCC 14; nothing to submit.
- **mt7603: let the dynamic sensitivity start from 0** → openwrt/mt76. Since `f7e9be8` the
  adaptive sensitivity of the 2.4 GHz radio never starts
  ([RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master)). **Not ready:** it
  needs the test on the router with a dev build that has debugfs (`Sensitivity:` moving on a busy
  channel, A/B of the channel busy time and the ping loss) first.
- **mt76x02: restart `mac_work` after a channel change (`0333`)** → openwrt/mt76
  ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)): `mt76_set_channel()`
  cancels `phy->mac_work`, and `mt76x02` lost the re-queue in `f4fdd7716290` ("partially move
  channel change code to core"), so `mt76x02_mac_work` (survey updates, `ampdu_stat` A-MPDU
  counters, beacon-hang MAC reset, ED/CCA monitor when turned on in debugfs, and stale TX
  status sweep) stops on the first channel set right after `mt76x2_start()` and never runs while
  the AP is up (`wdt_work` TX hang check is separate). Upstream draft covers `mt76x2/pci_main.c`,
  `mt76x2/usb_main.c` and `mt76x0/main.c`. Checked on the router (`acs-dev`, `acs-A`); submit
  after some days on the release. Still needed in mt76 master on 2026-11-20, which got fixes of
  the same kind on 2026-11-19 (`835858e42c` "keep mac_work running when a chanctx switch fails",
  `b6d31fda8f` for a failed ROC request).
- **mt76: reset operating channel survey on software scan (`0334`)** → openwrt/mt76
  ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)): `__mt76_set_channel()`
  clears `chan_state` only for non-operating channels, leaving `phy->main_chandef.chan` with hours
  of accumulated traffic during `mt76_sw_scan()`. Flushing via `mt76_update_survey()` under
  `dev->mutex` and zeroing `main_chandef.chan`'s `chan_state` under `dev->cc_lock` keeps ACS fair
  on AP restarts. **Submitted** on 2026-11-23 as
  [openwrt/mt76#1191](https://github.com/openwrt/mt76/pull/1191). The locks were checked for every
  driver that uses `mt76_sw_scan()` (mt7603, mt7615, mt7915, mt76x0 and mt76x2, PCIe and USB):
  the order is the one of `mt76_get_survey()`. `mac80211.c` of master with the change builds
  cleanly against the mac80211 of 25.12.
- **hostapd `471` and `472`: not for upstream.** OpenWrt main dropped
  `470-survey_data_fallback.patch` in `4fccf6885a` (2026-10-20): hostap `6d06b4b0781f` ("ACS:
  BSS-based interference computation") falls back to the count of networks when the survey data
  is insufficient, which `470` prevented. `471` changes `470`, so main has nothing to apply it to.
  `472` keeps `duration_advisory` local for drivers without `SET_SCAN_DWELL`.
- **mt76x02: optimize 5 GHz TX cleanup and status polling (`0328`–`0331`)** → openwrt/mt76
  ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)): submit **`0328`** (`mt76x02`:
  skip `mt76_queue_tx_cleanup()` in `mt76x02_clean_tx_queue()` for idle TX queues) first as the
  simplest, highest-yield change (~95 % of T2 savings: ~5.1 % CPU bus wait in download, ~40,000
  PCIe reads/s), then `0329`–`0331` with the site measurements. **`0328` submitted** on
  2026-11-26 as [openwrt/mt76#1193](https://github.com/openwrt/mt76/pull/1193), without a module
  parameter (an idle queue is always skipped), noting that only `mt76x2e` was tested with one
  5 GHz client. **`0329`–`0331` submitted** on 2026-11-26 as
  [openwrt/mt76#1194](https://github.com/openwrt/mt76/pull/1194), also without `tx_opt`
  (`0329` behind a new driver flag, `MT_DRV_TX_NO_REREAD`, set for mt76x0e and mt76x2e).
- **Test reports on open pull requests of openwrt/mt76** that the build carries: posted on
  2026-11-23 in [#1136](https://github.com/openwrt/mt76/pull/1136#issuecomment-7093102301) (RSSI
  from RCPI, `0325`: steady readings of two clients on the MT7628) and
  [#1166](https://github.com/openwrt/mt76/pull/1166#issuecomment-7093120326) (`0323`: the same hang
  seen here on 2026-11-03, no regression since 2026-11-06). None in #1138: the build never ran it.
- **Test openwrt/mt76#1138 on the router** (a candidate). Its three fixes come from a board whose
  radios sit on a PCIe host without MSI, INTx only, as the MT7612E on the MT7628 does:
  - ack all pending interrupt sources in `mt76x02_irq_handler()`, not only the masked ones;
  - do not enable the TX delay interrupt of mt76x2, the opposite of `0326`;
  - mt7603: queue the real EEPROM upload before `mt7603_dma_sched_init()`. A zeroed
    EFUSE_BUFFER_MODE message there latched blank power defaults and cost about 31 dB of 2.4 GHz
    TX power on that board. Whether this relates to the poor 2.4 GHz range of some v4 units
    (wiki) is unknown.

  It needs an image without `0326` and with #1138, flashed with the owner's OK, and an A/B of the
  2.4 GHz TX power and of the clients' RSSI. A result would make a test report for #1138 worth
  posting.
- **luci-mod-network: a field for the channels of automatic selection** → openwrt/luci (a
  candidate). The checkbox of channels 12–13 (`feeds-patches/luci/0002`) only toggles `channels`
  between `1-13` and `1-11`: too narrow for upstream. A general field for the `channels` list of
  `auto`, with validation of the input, would make it a special case.
  [openwrt/luci#6810](https://github.com/openwrt/luci/pull/6810) (2024) tried such a field. The
  maintainers asked first what it brings, then for validation, and discussed whether `channels`
  matters also outside `auto` (the fallback channels after a radar); it was closed. A new PR has
  to answer those points: new code, a test in a browser, and a discussion on when to show it.
- **ramips: ethernet: ralink: delay interrupt, set by `ethtool -C`** → openwrt/openwrt
  (`8a91c22f68`, [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)): over the cable
  0.67 → 0.54 CPU per Mbit/s downloading and a third of the interrupts, ping at idle 0.2 ms
  longer. **Not ready:** rebase onto `mtk_eth_soc.c` of main (DSA for the mt7620 switch,
  `napi_complete_done()` checked since `6a8098fbee`), decide whether upstream's default stays off
  (only `ethtool -C` turns it on), and test an image of main on the router.
- **igmpproxy: the `altnet` of the shipped configuration** → openwrt/packages. Its
  `list altnet 192.168.1.0/24` ties with the default LAN, so the reports of LAN clients count as
  coming from the upstream and no stream is forwarded
  ([RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)). The line came with the
  package in 2021, and issue openwrt/packages#22410 (2023) reports the same. **Submitted** on
  2026-11-23 as [openwrt/packages#31417](https://github.com/openwrt/packages/pull/31417)
  (`altnet 0.0.0.0/0`, with the QEMU bench of 2026-11-01). The build leaves IPTV out, so there is
  nothing to drop here.
- **mt76: warnings when the modules are unloaded** → openwrt/mt76 (a report, found 2026-11-08 while
  modules were swapped on the debug image). `rmmod` of `mt76x2e` and `mt7603e` gives
  `WARNING … at net/core/dev.h:159 page_pool_disable_direct_recycling` from `mt76_dma_cleanup()` →
  `page_pool_destroy()` (four times, stock code), and the next `wifi up` with the reloaded modules
  gave `WARNING … at kernel/softirq.c:781 tasklet_clear_sched` ("tasklet SCHED state not set: func
  0x0"): a tasklet of the removed driver was still scheduled. Normal use never unloads them;
  reproduce on a clean debug image (`rmmod mt76x2e`) before the report.
- **https_dns_proxy (the program): log the missing HTTP/2 once** → aarond10/https_dns_proxy.
  With a libcurl without HTTP/2 every request logs `Setting HTTP/2 version failed`
  (`https_set_request_version()` in `src/https_client.c`; 399 lines in the first hour on the
  router). It could check `curl_version_info()` for HTTP/2 at the start, warn once and use
  HTTP/1.1. **A candidate, not prepared:** this build has HTTP/2 now
  ([RESEARCH.md section 14](RESEARCH.md#14-encrypted-dns-doh)).

- **base-files and libubox: the GRO default of `board.json`** → openwrt/openwrt and
  openwrt/libubox. `ucidef_set_network_device_gro` (`01d675687c`, 2023) writes `"gro": "0"`, a
  string, and netifd's `config_get_default_gro()` takes only a boolean, so the helper does nothing;
  and `json_load` of jshn turns a `-` in a key into `_`, so an entry for `phy0-ap0` does not
  survive a later `board.d` script (`99-default_network` always runs last). Both shown on the QEMU
  bench on 2026-11-06 ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)); no board of
  the tree calls the helper. **A candidate, not prepared:** the build uses device sections
  instead. The first fix is one line (`json_add_boolean`); the second needs jshn to keep the
  original key on load.

## When upstream merges

Each patch the fork carries gets an item here: what it waits for, and when to drop it.

- **The mt7603 sensitivity fix** (`package/kernel/mt76/patches/0322-*.patch`). After the test on the router,
  submit it to openwrt/mt76 ([AGENTS.md](AGENTS.md#upstream-contributions)); drop it once the mt76
  of the build has it.
- **WAN isolation of `rt3050-esw`** (`target/linux/ramips/files/drivers/net/ethernet/ralink/esw_rt3050.c`,
  checked on the router on 2026-11-03): comment on openwrt/openwrt#25123 first (To submit upstream);
  drop the change once the driver of a release keeps the WAN port isolated until it is configured,
  with this fix or another one.
- **https-dns-proxy: the backup of an empty dnsmasq server list** (`feeds-patches/packages/0001-*.patch`):
  the fix is waiting in [mossdef-org/https-dns-proxy#13](https://github.com/mossdef-org/https-dns-proxy/pull/13)
  (our openwrt/packages#31416 was closed in its favour); drop it once the feed of the build tests
  that the backup exists.
- **The open pull requests of openwrt/mt76** (`0323` #1166, `0324` #941, `0325` #1136, taken on
  2026-11-06): drop each one when mt76 has it, or adapt it to the version that is merged. `0323`
  is covered in master by `4cc2907f` ("mt7603: avoid deadlock on failed channel config", David
  Bauer, 2026-11-03): drop it once the mt76 of the build has that commit.
- **The 22 mt76 commits** (`0300`–`0321`): drop each one that the mt76 of a new OpenWrt release contains
  ([UPGRADING.md section 2.2](UPGRADING.md#22-merge-the-new-tag)).
- **The 5 GHz TX optimizations** (`0328`–`0331`, submitted as openwrt/mt76#1193 and #1194 without
  `tx_opt`): drop each one when the mt76 of the build has it, or adapt the remaining patches and
  `tx_opt` bits around what was merged.
- **ACS driver fixes** (`0333`, `0334`): drop `0333` when upstream `mt76` restores `mac_work` re-queue
  in `mt76x02` `set_channel`; drop `0334` when `mt76_sw_scan()` resets the operating channel's
  survey.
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
  `target/linux/ramips/files/drivers/net/ethernet/ralink/`): drop the change once the driver of a
  release has it.
- **GCC 15.3.0** (three commits of OpenWrt main, [UPGRADING.md section 1.1](UPGRADING.md#11-this-builds-commits)):
  drop them once the series builds 15.3.0 or newer by default.
- **WAN link watch** (`files/etc/init.d/a5v4-wan-watch`, `files/usr/libexec/a5v4-wan-watch`,
  [RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)): drop the service when OpenWrt moves
  `mt76x8` to DSA (mainline `drivers/net/dsa/mt7628.c`), which gives each switch port its own
  netdev and carrier.

## Deferred

Postponed by the owner on 2026-11-07, with PPPoE on the router (the bench covers it):

- **mt7603 hangs when the 2.4 GHz radio is reconfigured under load** (the deadlock fix `0323` is in the build) (seen on 2026-11-03, a serious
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
  has the same code. Taken as `0323` (2026-11-06); the MCU timeout itself stays, but the watchdog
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
  `c6e5cfe469` (2026-11-19); what fits this router is taken, the PPPoE finding is under [Open decisions](#open-decisions).
- **25.12.7 (Linux 6.12.113 or newer; `openwrt-25.12` has 6.12.116 since 2026-11-10).** Merge the tag
  ([UPGRADING.md section 2](UPGRADING.md#2-minor-release-eg-25126--25127)).
  Drop the eleven cherry-picks taken ahead of 25.12.7 (`ca-certificates` `4a686570eb`, `musl`
  `1684a761a3`, `dnsmasq` `514fad5218`, `libubox` `6c57f7cd04`, `uhttpd` `5c334c12e2` and
  `d4cb702258`, `wifi-scripts` `29bc851e50`, `4522c07608`, `e46e210884`, `2ab43560b1` and `a5349c0234`) and kernel patch
  `977` (Linux 6.12.113 already has them). Kernel patch `978`
  (`pskb_expand_head()`, net-next `c7d8bc3dd511`) stays until the kernel takes it. This build does not use the official kmods, so the kernel version does not have to match a
  release; still, merge release tags, and cherry-pick single fixes of `openwrt-25.12` in between.
  Check the mt76 patches against the new release and the size budget.
  It also brings ucode of Git HEAD 2026-07-09 with backports (nl80211, ubus) and, with 6.12.114–116, two flowtable fixes
  ("avoid num_encaps underflow on bridge VLAN untag", "drop existing skb dst before skb_dst_set_noref()"): the bench's
  offload checks, then the update page (its rpcd plugin is ucode), LuCI and Wi-Fi on the router.
