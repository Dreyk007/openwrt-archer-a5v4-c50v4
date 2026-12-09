# Upgrading to a New OpenWrt Release

This document describes how to move the `a5v4-25.12` branch of this repository to a new OpenWrt release:

* [Minor release](#2-minor-release-eg-25126--25127) — a new point release of the same series (e.g. 25.12.6 → 25.12.7). Done by **merging** the new upstream tag.
* [Major release](#3-major-release-eg-2512--26xx) — a new release series (e.g. 25.12 → 26.xx). Done by creating a **new branch** from the new upstream tag and **porting** (cherry-picking) the fork's commits.

Before an update, read [TODO.md](TODO.md): it lists the fork's patches to drop once upstream has the fix, and the deferred candidates to look at with a new release.

Unlike the AX3200 build this one does not use the official package repository or its kernel modules, so there is no vermagic to follow and no kernel configuration parity to keep. Instead, every update has to keep the kernel configuration of this build intact ([2.5](#25-build-and-check-the-kernel-configuration)), pass the QEMU bench and fit the flash and RAM budget ([Appendix B](#appendix-b-flash-and-ram-budget-check)).

**Contents:** [1. What the branch consists of](#1-what-the-branch-consists-of) · [2. Minor release](#2-minor-release-eg-25126--25127) · [3. Major release](#3-major-release-eg-2512--26xx) · [Appendix A](#appendix-a-simulating-a-merge-without-touching-the-working-tree) · [Appendix B](#appendix-b-flash-and-ram-budget-check) · [Appendix C](#appendix-c-on-device-verification) · [Appendix D](#appendix-d-changes-of-openwrt-ax3200)

---

## 0. Prerequisites

```bash
# Remotes: origin = this fork, upstream = official OpenWrt
git remote -v
git remote add upstream https://github.com/openwrt/openwrt.git   # only if it is missing

# Start from a clean working tree
git status

# git >= 2.38 is needed for "git merge-tree --write-tree" (Appendix A)
git --version
```

Release tags of this build follow the scheme `v<openwrt-version>-a5v4-r<N>`, e.g. `v25.12.6-a5v4-r1`.

---

## 1. What the Branch Consists Of

`a5v4-25.12` = upstream release tag **`v25.12.6`** **+** the initial commit of the GitHub repository (merged once with `--allow-unrelated-histories`) **+** this build's commits.

```bash
BASE=v25.12.6                                                 # upstream tag the branch is based on
git log --oneline --no-merges $BASE..a5v4-25.12               # this build's commits
git log --oneline --first-parent $BASE..a5v4-25.12            # including the merges
```

### 1.1. This build's commits

**New files** (cannot conflict with upstream):

| File | Purpose |
|---|---|
| `LICENSE` | GPL-2.0 text from the initial commit of the GitHub repository, so that GitHub shows the license; OpenWrt's own are `COPYING` and `LICENSES/` |
| `build.sh` | Build script after the one of openwrt-ax3200, without vermagic, BPF toolchain and update check: feeds (every feed restored to its commit, then `feeds-patches/<feed>/*.patch`), the seed (`--seed`, default `a5v4.config`) or the same seed for the QEMU bench (`--qemu`: malta/le with `mac80211_hwsim`, `pcnet32` and the Wi-Fi drivers of the router), the compiler flags of the programs (`-O2 -march=24kec -mtune=24kec` without MIPS16, the only ones since 2026-11-18; [RESEARCH.md section 5](RESEARCH.md#5-compiler-and-flags)), `--ccache`, `--dev` (a debug image for diagnostics on the router, never released: debugfs, kernel symbols, SysRq, perf events, tracepoints, hung task, soft lockup and workqueue stall reports, `TRIM_UNUSED_KSYMS` off, `kprof`, `udpblast`, `ethtool` and `iperf3` in the image (`package/utils/a5v4-diag`), `perf`, `tcpdump` and `strace` as packages for `/tmp`, no AmneziaWG; [AGENTS.md](AGENTS.md#building-and-testing)), the kernel fragment `a5v4-kernel.config` → `env/kernel-config` (with the hash of `a5v4-ksyms.txt`, so that a changed whitelist configures the kernel again), a clean target build (`make clean`) when the toolchain or the global compiler flags of the programs change (`build_dir/a5v4-build-key`), `SOURCE_DATE_EPOCH` from the last commit, a check that every package of the image is selected and every busybox link names an applet of the build (otherwise the packages that pull in others, or busybox, are built again), a size report (`bin/targets/*/size-report.txt`), two kernel checks that stop the build (every line of the fragment is in the final kernel configuration; every symbol that a module of the image takes from the kernel is exported, `kernel-symbols.txt`; modpost only warns, `KBUILD_MODPOST_WARN=1`, so that a module built outside the kernel tree that needs a symbol missing from the whitelist reaches this check instead of stopping the build before the list exists) and `sha256sums`; the release information for the update check in `files/etc/a5v4_release` (`RELEASE`, `REPO`, `COMMIT`: the workflow passes `A5V4_RELEASE` and `A5V4_REPO`, a local build has no release and takes the repository from the `origin` remote unless that is `openwrt/openwrt`; git ignores the file, so it does not make the tree count as changed for `SOURCE_DATE_EPOCH`) |
| `a5v4-kernel.config` | Kernel configuration fragment: the modules the image always loads built in (the VPNs stay modules, loaded when a tunnel is created), the approved options off ([RESEARCH.md section 3](RESEARCH.md#3-size-of-the-kernel)), `TRIM_UNUSED_KSYMS` with the whitelist |
| `files/etc/uci-defaults/99-a5v4-defaults` | Defaults of the first boot, once per configuration (marker `a5v4.defaults.applied` in `/etc/config/a5v4`, which sysupgrade keeps): software flow offloading, `drop_invalid`, SSH (`dropbear` `Interface`) only on the LAN, the WAN zone and the global defaults drop (input and forward, only from the stock `REJECT`; `Allow-Ping` stays), the NTP server on. DoH as in openwrt-ax3200, with a marker of its own (`a5v4.defaults.doh`): `https-dns-proxy` `dnsmasq_config_update '*'`, `force_dns '0'`, `conn_loss_time '30'`. ACS presets with a marker of their own (`a5v4.defaults.acs`): adds missing per-band ACS defaults (`channels '1-11'`, `acs_chan_bias '1:0.6 6:0.6 11:0.6'`, and `acs_num_scans=2` on 2.4 GHz; `acs_exclude_dfs '1'`, `acs_num_scans=1`, and `min_tx_power=15` on 5 GHz) on upgrades without overwriting user channels, custom `channels`, `acs_chan_bias`, or other `hostapd_options` entries. On every flash, before the marker check: the release of `/etc/a5v4_release` after the version in `OPENWRT_RELEASE` of `/usr/lib/os-release` (as `99-custom-settings` of openwrt-ax3200), which LuCI's Overview shows as the firmware version and `ubus call system board` reports, e.g. `OpenWrt 25.12.6 r33311-981c978eff a5v4-r1`; a local build has no release and keeps the version |
| `files/etc/init.d/a5v4-threaded-napi` (new) | Threaded NAPI on `eth0`, which netifd has no option for: writes 1 to `/sys/class/net/eth0/threaded` at every boot (`START=11`, after the boot script has loaded the modules); `a5v4.network.threaded_napi '0'` and `start` turn it off. An init script, not a hotplug script: the built-in driver creates `eth0` before procd starts, and procd's coldplug announces only devices with a device node, so no `add` event of `eth0` ever reaches `/etc/hotplug.d/net` on the router (on QEMU's malta `eth0` is a module and gets one). Goes together with GRO off (patch 601 below; [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)) |
| `files/etc/init.d/a5v4-wan-watch` (new) | Procd service (`START=99`, `respawn`, reload triggers `network` and `a5v4`) that runs `/usr/libexec/a5v4-wan-watch` to restart the WAN interfaces when the WAN switch port comes back up after losing link ([RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)). On by default; `a5v4.network.wan_watch '0'` and `reload` turn it off. Passes the resolved switch, ports and interfaces as command arguments so procd restarts the daemon only when the WAN configuration changes; runs `idle` (no polling) when `wan` is not on a switch VLAN. Carries test-only options `wan_watch_link_file` and `wan_watch_interval` for the QEMU bench |
| `files/usr/libexec/a5v4-wan-watch` (new) | POSIX shell script (`detect`, `watch`, `idle`): resolves the WAN switch, its untagged non-CPU WAN port(s) and all enabled netifd interfaces on the WAN device from `/etc/config/network` and `/etc/board.json`; polls `swconfig dev <sw> port <p> get link` every 15 s (confirming a new down reading after 5 s so a ~2 s switch reset on `network reload` is ignored), logs one line via `logger` and calls `ifup` on every WAN interface once when a port returns. Stopgap until OpenWrt moves `mt76x8` to DSA ([TODO.md](TODO.md#when-upstream-merges)) |
| `files/etc/config/watchcat` (new) | An empty configuration of watchcat (a comment only), in place of the package's rule that reboots after 6 h without a reply from 8.8.8.8: watchcat starts nothing until a rule is added in LuCI ([RESEARCH.md section 10](RESEARCH.md#10-what-the-image-leaves-out)). A new rule of the package's `watchcat.config` does not reach the image: compare it at each update |
| `target/linux/generic/hack-6.12/601-net-leave-GRO-off-on-new-network-devices.patch` (new) | `register_netdevice()` turns on GSO for a new network device but not GRO, so every interface starts without GRO: `eth0`, every Wi-Fi interface (access points, a guest network, the client of travelmate), the tunnels of WireGuard and AmneziaWG. GRO stays changeable: a device section with `option gro '1'` (netifd) or `ethtool` turns it on, with fraglist (patch 600 of OpenWrt). Without TX checksums and segmentation in hardware, GRO costs this router more than it saves ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). A generic patch, so the QEMU build has it too. Refresh it when `register_netdevice()` changes; not for upstream (a choice of this build) |
| `a5v4-ksyms.txt` | Whitelist of `TRIM_UNUSED_KSYMS`: the symbols that the modules of the image take from the kernel (those built outside the kernel tree need it: mac80211, mt76, `amneziawg`, `mac80211_hwsim` of the bench); the union of `kernel-symbols.txt` of the router and of the QEMU build |
| `package/kernel/mt76/patches/0300-*.patch` … `0322-*.patch` | 22 fixes of `openwrt/mt76` master for mt7603, mt76x02/mt76x2 and the common code these drivers call (each says `cherry picked from commit …`), in upstream order, and `0322` the own fix of the mt7603 dynamic sensitivity ([RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master); since 2026-12-07 v2 of openwrt/mt76#1198, which also caps the threshold at `sensitivity_limit` and selects the default gain when the margin is below −100 dBm). Drop each one the mt76 of a new release contains ([2.2](#22-merge-the-new-tag)) |
| `package/kernel/mt76/patches/0324-*.patch` … `0327-*.patch` (new, 2026-11-06/07) | Two open pull requests of `openwrt/mt76` for mt7603, not merged when taken (each names its PR): `0324` #941 sets the EDCA parameters again after a change of the slot time, `0325` #1136 reports RSSI from RCPI instead of IBRssi and drops the EEPROM RSSI offsets. `0326` own: the module parameter `delay_int` of `mt76x02_lib` (written to `MT_WPDMA_DELAY_INT_CFG` at `wifi up`; 0x9032880a by default since 2026-11-07, 0 turns it off) uses the delay interrupts of the WPDMA in place of the per-frame ones; the interrupt handler acks the raw status (from PR #1138), and the unused TX setting of the init table of mt76x2 goes. `0327` own: the same parameter for `mt7603e` (`MT_DELAY_INT_CFG`; its status bits 22 and 23, found on the router, are in no header), on by default, and written again by the watchdog reset. Drop 0324 and 0325 when mt76 has them; 0326 and 0327 need `param_ops_uint` in `a5v4-ksyms.txt` |
| `package/kernel/mt76/patches/0328-*.patch` … `0331-*.patch` (new, 2026-11-12) | Own 5 GHz TX-path optimizations for `mt76x02` (`mt76x2e`), gated by the bitmask module parameter `tx_opt` of `mt76x02_lib` (`0xf` = 15 by default; writable at `/sys/module/mt76x02_lib/parameters/tx_opt`, `0` disables all four): bit 0 (`0328`) skips `mt76_queue_tx_cleanup()` in `mt76x02_clean_tx_queue()` when `q->queued == 0`, bit 1 (`0329`, shared `dma.c` via `dev->mt76.tx_no_reread`) stops re-reading the ring's DMA index (`dma_idx`, `mt76_dma_read_dma_idx()`) after reaping when `q->tail == last`, bit 2 (`0330`) skips polling `TX_STAT_FIFO` in `mt76x02_tx_complete_skb()` for frames that requested no status (by the packet ID alone since 2026-12-07, v2 of openwrt/mt76#1194), and bit 3 (`0331`) skips the status FIFO poll at TX NAPI entry. `0328`–`0331` share `param_ops_uint` in `a5v4-ksyms.txt` and rely on `dev->mt76` zero-init so `tx_no_reread` stays off on `mt7603e`. Drop each when upstream takes it (`0328` is safest to submit first, [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)) |
| `package/kernel/mt76/patches/0334-*.patch` (new, 2026-11-19) | In `mt76_sw_scan()` (`mac80211.c`), takes `dev->mutex`, flushes hardware counters with `mt76_update_survey(phy)`, and zeroes the operating channel's `chan_state` under `dev->cc_lock` so a software scan or ACS on restart does not keep hours of prior AP traffic on `phy->main_chandef.chan` against one dwell on every other channel ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)). Drop when upstream `mt76` has it |
| `package/kernel/mt76/patches/0335-*.patch` … `0345-*.patch` (new, 2026-11-29) | 11 fixes of `openwrt/mt76` master after `0936617` (each says `cherry picked from commit …`), in upstream order: the RX replay state of group addressed frames per group key id and TID and its use in mt7603 (`f79265b4`, `d5d79625`), the group wcid of a vif in mt76x02 (`dd33d3d5`), the PN check of A-MPDU frames at their release (`aa7fc239`), the PN check of the other AES ciphers and of an MLD peer, with `mt76_wcid_primary()` (`3c17c4d9`, `59b149d2`, `2c84469c`), consecutive failed PSE resets of mt7603 (`40f70d42`), the QoS control read of mt76x02 (`945b8e4a`), and the upstream versions of the dropped own patches: `4cc2907f` in place of `0323` (the same deadlock on a failed channel config) and `281d2406` in place of `0333` (the same missing re-queue of `mac_work`). `0335` is `2c84469c` with its `mt76.h` hunk only, `0337`, `0343` and `0344` carry 25.12 context; the patches say so with `[adapted: …]`. Drop each one the mt76 of a new release contains ([RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master)) |
| `package/network/services/hostapd/patches/471-*.patch` (new, 2026-11-19) | Extends OpenWrt's `470-survey_data_fallback.patch`: when ACS survey entries lack noise floor, channel time, or busy time (both `mt7603e` and `mt76x2e` report no noise floor), logs one `MSG_INFO` summary per missing field per ACS run (up to three lines over all scans) instead of logging `MSG_INFO` on every survey call across all scans. Check against `470-survey_data_fallback.patch` when hostapd updates |
| `package/network/services/hostapd/patches/472-*.patch` (new, 2026-11-19) | Adds `acs_scan_duration` (`0..1000` ms, default `0` = unchanged) in `hostapd` (`acs.c`, `ap_config.[ch]`, `config_file.c`, `hostapd.conf`, `wpa_supplicant/scan.c`) and adds `duration_advisory` to `struct wpa_driver_scan_params` (`src/drivers/driver.h`, `src/drivers/driver_nl80211_scan.c`): converts `acs_scan_duration` ms to TUs and lets `nl80211_scan_common()` send `NL80211_ATTR_MEASUREMENT_DURATION` when `duration_advisory` is set and `duration_mandatory` is clear even if the driver does not advertise `WPA_DRIVER_FLAGS_SUPPORT_SET_SCAN_DWELL` (`mac80211` software scans honor `scan_req->duration` as a minimum dwell without advertising `SET_SCAN_DWELL`). Stays local; check `driver.h`, `driver_nl80211_scan.c`, and `wpa_supplicant/scan.c` on hostapd updates |
| `docker/Dockerfile`, `docker/run.sh` | Build container (Debian testing) with the prerequisites of the OpenWrt build and the tools of the QEMU bench (`xl2tpd` for L2TP LNS, `pppoe`, `wireguard-tools`, `iperf3`, …). `run.sh` rebuilds the image when the Dockerfile changes and runs a command with the checkout at `/work`: as the owner of the checkout, or as root with network rights inside the container (`--bench`); it passes `A5V4_RELEASE` and `A5V4_REPO` of the release workflow on to `build.sh` |
| `reference.config` | The official build configuration of 25.12.6 (`config.buildinfo` of ramips/mt76x8) reduced to `tplink_archer-c50-v4`: the reference for size comparisons |
| `a5v4.config` | Seed of this build, written with `scripts/diffconfig.sh`; it starts as `reference.config`, follows the decisions of [RESEARCH.md section 10](RESEARCH.md#10-what-the-image-leaves-out), and includes WAN L2TP (`xl2tpd`, `ppp-mod-pppol2tp`, `kmod-pppol2tp`, `kmod-l2tp`) firmware updates from LuCI (`luci-app-fwupdate`, `luci-i18n-fwupdate-ru`) and watchcat (`watchcat`, `luci-app-watchcat`, `luci-i18n-watchcat-ru`) |
| `tests/router/router-bench.sh` | Measurements on the router for an A/B of two images (it served the A/B of the compiler flags, 2026-11-03): memory and private memory of the daemons, idle CPU, timed runs of busybox, ucode, `jsonfilter`, `ubus`, `uci`, `wg` and `nslookup` on the same input in both profiles, and the timeline of the last boot from `dmesg` and `logread`. Depends on the log messages it looks for (preinit, procd, `rt3050-esw`, `br-lan`, netifd) |
| `tests/router/luci-bench.sh` | Server-side timing of LuCI on the router for the A/B of the profiles: the HTML of the Overview page and the ubus calls of the Overview, Wireless and Firewall pages in one JSON-RPC batch each, through uhttpd with a temporary session that has root's rights (created over ubus, no password), plus `MemAvailable` and the memory of uhttpd and rpcd. With `luci-app-fwupdate` in the image, its `notice` call goes into the Overview batch and is timed alone too. Depends on the paths and ubus methods of LuCI's views and on the session check of `dispatcher.uc` (access groups by name) |
| `tests/router/kprof.c` (new) | A system-wide CPU profiler of 14 KB for the debug image (`build.sh --dev`): samples through `perf_event_open` (CPU cycles, cpu-clock as a fallback) from its start and names the samples afterwards, so that a CPU busy with traffic delays only the report; prints the share of each kernel function with its main callers and of each process, the CPU time by kind and the traffic of every interface over its window, and how late its own 100 ms timer ran (how long a process at normal priority waits for the CPU). `perf` takes 6 MB of RAM in `/tmp`, which pushes the debug image into re-reading the flash. The static functions of modules are stripped, so it can write the module samples as module+offset for `modsym.py`. Built with the toolchain of the build tree (AGENTS.md) or by `package/utils/a5v4-diag`. |
| `tests/router/udpblast.c` (new) | UDP load from the router to a client for Wi-Fi tests: datagrams of one size to an address for a time, as fast as the stack takes them or at a rate; an unconnected socket, so that ICMP port unreachable does not fail the sends. |
| `tests/router/udptest.sh` (new) | UDP from the router to one Wi-Fi client (`udpblast`) while `kprof` samples: rate on the interface, retries and failures of the station, channel survey, flash reads and page refaults, CPU. |
| `tests/router/dbglog.sh` (new) | Read-only log of the debug image every few minutes: sensitivity and false CCA of mt7603, aggregation of both radios, the AGC of mt76x2, and per station the power save flag, filtered frames, counters and the best rates of minstrel. Depends on the debugfs files of mt76 and mac80211. |
| `tests/router/hangload.sh` (new) | Width switches of the 2.4 GHz radio (HT40 with and without the coexistence scan, HT20) while a UDP stream keeps the TX queues full, to catch the mt7603 hang (TODO.md); collects the stacks of stuck tasks and SysRq `w`. The configuration file goes back to the original after each switch. |
| `tests/router/abwatch.sh` (new) | Profiles of real traffic without anybody at the site: when the CPU is busy, `kprof` samples for 20 s with the traffic counters, while GRO on `eth0` and both radios takes the next of three states (with fraglist, without fraglist, off); back to the default at the end. Needs `ethtool` in `/tmp`. |
| `tests/router/spitest.sh` (new) | Read test of the SPI flash at higher clocks through `test_speed_hz` (below), or with `-r` through `test_read_speed_hz` (the Fast Read alone): the partitions that do not change, everything but `rootfs_data`, read at the device tree's clock for reference and then several times at each test clock, compared by SHA-256, and the raw read rate of `rootfs` at each clock; read-only. |
| `tests/router/labtest.sh` (new) | Router side of the iperf3 tests with clients at the site: in a 240 s cycle that the clients keep by the clock, one state per cycle (A: GRO with fraglist and flow offloading, B: GRO without fraglist, C: no GRO, D: no flow offloading without a commit, T: threaded NAPI on `eth0`, U: no GRO and threaded NAPI), and `kprof` from 2 s before each client's run for 22 s, at absolute times (a run that saturates the CPU can starve the script itself for many seconds); module samples per run for `modsym.py`; back to the default at the end. |
| `tests/router/iperf-pc.ps1` (new) | iperf3 client loop for a Windows PC with both a cable and Wi-Fi to the router: download and upload over the cable at 0 and 30 s, over Wi-Fi at 60 and 90 s of the cycle, bound to each adapter's address, to ports 5201 and 5202 of an iperf3 server on the internet. |
| `tests/router/iperf-phone.sh` (new) | The same for an Android phone in Termux: download and upload at 120 and 150 s of the cycle, to port 5203. |
| `tests/router/wifitest.sh` (new) | Router side of the tests with a phone running `iperf-phone.sh`: in its 240 s cycle UDP to the phone (`udptest.sh`), iperf3 of the router through the WireGuard tunnel up and down, `kprof` (or, with `KPROF=none`, only the CPU and traffic from `/proc`) over the phone's runs with its retries and failures; one state per cycle as in `labtest.sh`; with `REVIVE=1` both radios go down for 45 s after a cycle whose download moved less than 5 MB, which frees a hung iperf3 on the phone. |
| `tests/router/grocheck.sh` (new) | Checks that netifd's `gro` device option reaches `eth0` and the Wi-Fi interfaces: device sections with `gro 0`, a restart of the network, `wifi up radio0`, the original configuration back; reboots with the original if the router stays offline 5 minutes. |
| `tests/router/hangtcp.sh` (new) | Width switches of the 2.4 GHz radio 8 s into the phone's TCP download and upload (the mt7603 hang), only when the radio sends at least 5 Mbit/s; the evidence to `/root`, an optional reboot after a hang. |
| `tests/router/bandswitch.sh` (new) | Moves a phone between the 2.4 and 5 GHz access points (the radio it is on taken down, or a deauthentication with a ban) and logs the time of each move and hostapd's steps (SAE, 4-way handshake, DHCP). |
| `tests/router/unstick.sh` (new) | Answers the retransmissions of a phone's hung iperf3 control connection with a TCP reset, from an nftables table of its own. |
| `tests/router/irqlab.sh` (new) | Router side of the A/B tests with clients at the site: one state per 240 s cycle of `iperf-pc.ps1` and `iperf-phone.sh` (N, E, W: the delay interrupts of `eth0` and of the MT7612E), `kprof` and the interrupts per second over each run, UDP from the router to a phone in slot 0. |
| `tests/router/modsym.py`, `tests/router/modlines.py` (new) | Host side: name the module samples of `kprof` per function (`modsym.py`) and per source line (`modlines.py`, `addr2line` of the toolchain) with the unstripped `.ko` of the build tree. The run-time address of each section comes from the global functions that `/proc/kallsyms` of the router lists; the modules of the tree must be those of the image (compare the `.text` of the router's copy). They need pyelftools: run them in the build container. |
| `tests/router/autolab.sh`, `tests/router/iperf-phone-auto.sh`, `tests/router/iperf3-server.cmd` (new) | Unattended and attended A/B sessions of the 5 GHz TX switches of the debug series (`tests/mt76-debug`): states `A`–`F` of the switches, one per 240 s cycle, UDP from the router and the clients' TCP slots, the accounting chain of each run (sender → netdev → aqm → station → completions), `kprof`, and stop rules (TX hang, kernel warning, the phone gone, MemAvailable). The phone (Termux) and the PC (a Windows task) poll the router's session page on port 5299 and run their iperf3 slots by the clock. Site data (`PMAC`, `PCMAC`, …) comes from the environment or `/tmp/site.env` |
| `tests/router/run24.sh` (new) | A 24-hour guard of the debug series' switches: every 60 s the stop rules (TX hang or mt7603 reset, a kernel warning or MCU timeout, status timeouts above 60 an hour or 1 %, MemAvailable below 6 MB), which set every switch to 0; every 5 minutes the counter deltas and the new hostapd lines; every 4 hours a 20 s burst to the phone (`PMAC`) with its accounting chain. Never writes to the flash |
| `tests/router/csa_round.sh` (new) | One round of the channel-switch test: UDP to the phone (`PMAC`), `switch_chan` 52 → 36 → 52 through hostapd's ubus, then the CSA times, the accounting chain, the status and MCU counters, `dmesg` and the resets |
| `tests/router/irqsum.py` (new) | Host side: the summary of an `irqlab.sh` or `autolab.sh` log per run and state (Mbit/s, idle, busy per Mbit/s, interrupts, timer lateness, the phone's retries and ping) with the mean and the spread of each value |
| `tests/router/acstest.sh` (new) | Automatic channel selection on the router ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)). `run` makes one ACS run on one radio with the given `channels`, `hostapd_options`, bias or DFS exclusion, and records the time to `ACS-COMPLETED` and `AP-ENABLED`, the choice, the `ACS:` log lines and the survey. `ref` makes a series of long passive scans (`iw … scan duration … ap-force passive`) as a reference of the channel load. Both write only to `/tmp/acstest`. The original `/etc/config/wireless` goes back through a trap and a detached watchdog, also when the session drops. A second run, a cleanup or a restore refuses while a run or a watchdog is alive. Needs hostapd's ubus (`get_status`) and `iw` |
| `tests/router/acssum.py` (new) | Host side: from the logs of `acstest.sh`, the foreign load per channel (the operating channel minus its own BSS RX and TX; the per-scan clear of `0334` is detected), the 2.4 GHz scores by hostapd's rule and by 20 MHz overlap, the 5 GHz VHT80 blocks, and the regret of each choice |
| `tests/mt76-debug/0328-*` … `0332-*`, `0399-*` (new) | The debug series of the 5 GHz TX research as it ran on `T3-d`: `0328`–`0331` with debugfs switches in place of `tx_opt`, `0332` (descriptor walk, dropped) and the counters `0399`. Not applied by the build (`AGENTS.md`, Diagnostics) |
| `package/utils/a5v4-diag/Makefile` (new) | The package of the debug image's own tools: `kprof` and `udpblast` built from `tests/router`, and the scripts of `tests/router` in `/usr/share/a5v4-diag`. Only `build.sh --dev` selects it. |
| `target/linux/ramips/patches-6.12/950-spi-mt7621-add-a-test-clock-parameter.patch` (new) | `spi-mt7621`: the parameter `test_speed_hz` (`/sys/module/spi_mt7621/parameters/`) runs every transfer at that clock instead of the device tree's, so that a faster flash clock can be tried on a running system (`tests/router/spitest.sh`) before a device tree is built with it; `test_read_speed_hz` does the same for messages with dummy bytes only (the Fast Read with `m25p,fast-read`), so status and write commands keep a clock the flash allows for them. 0, the default, changes nothing. Refresh it when the driver changes. |
| `target/linux/ramips/dts/mt7628an_tplink_archer-c50-v4.dts` | The SPI flash at 48.3 MHz for any chip (`spi-max-frequency` 50 MHz: the bus clock of 193.3 MHz divided by 4) instead of the 10 MHz of `mt7628an_tplink_8m*.dtsi`, within the datasheets of every chip known on these boards; 64.4 MHz (`openwrt,fast-frequencies`) for any chip that passes a read check at boot (patch 951). The GD25Q64 of the test unit read back the same at 64.4 MHz; 96.7 MHz corrupted reads, with Fast Read too ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). The boot and every page the kernel reads again from squashfs wait less on the flash. |
| `target/linux/ramips/patches-6.12/951-mtd-spi-nor-a-faster-clock-after-a-read-check-at-boot.patch` (new) | spi-nor: the flash node's `openwrt,fast-frequencies` (highest first): the chip reads the first 128 KiB at `spi-max-frequency`, then twice at each clock, and keeps the first clock whose reads are equal, before its partitions are registered; if none passes it keeps `spi-max-frequency`. The optional `openwrt,fast-flash` (pairs of JEDEC ID and CRC-32 of the SFDP, 0 for any) limits it to listed chips; this board does not use it. `dmesg` logs the chip (JEDEC ID, SFDP CRC-32) and its clock. Not for upstream as it is (a vendor-neutral binding would be needed). |
| `target/linux/ramips/patches-6.12/977-ipv4-free-inet_opt-and-ireq_opt-after-an-RCU-grace-period.patch` (new) | ipv4: backport from Linux 6.12.113 (`kfree_rcu` for `inet_opt` and `ireq_opt`, CVE-2026-98432; practically unreachable on this single-core `PREEMPT_NONE` kernel without `MPTCP`, taken while two lines). Drop with Linux 6.12.113 (25.12.7). |
| `target/linux/ramips/patches-6.12/978-net-skbuff-don-t-BUG-on-bad-arguments-to-pskb_expand_head.patch` (new) | net/skbuff: backport net-next commit `c7d8bc3dd511` so `pskb_expand_head()` returns `-EINVAL` with `WARN_ON_ONCE()` instead of `BUG_ON()` on negative headroom or a shared `skb` (reported in openwrt/openwrt#25935 over L2TP and #26151). Drop when the kernel has `c7d8bc3dd511` (not queued for stable 6.12). |
| `target/linux/ramips/patches-6.12/979-*.patch` … `983-*.patch` (new, 2026-11-29) | Five ppp and pppoe fixes of Linux mainline after the lockless code that 25.12 backports in `622`–`624`, from openwrt-ax3200 `ce9b12a1f3`: `e7b01bc0202a` waits for RCU readers before a socket is cleared or reused (the lookup could miss a live session in the same hash bucket and drop its packets), `b5b8c81836e2` deletes a session's hash entry only for its own socket (a failed duplicate connect no longer cuts a live session off), `1e860f42f41c` rereads the CCP header after `pskb_may_pull()`, `406bf2dc8d6d` drops discovery frames without a MAC header, `ff393252f99f` hashes the session with word loads. Each patch names its upstream commit; drop it when the kernel has that commit |
| `target/linux/ramips/patches-6.12/984-*.patch` (new, 2026-11-29) | `generic/pending-6.12/650` (PPPoE GRO) updated to the version merged in Linux v7.2 (`55a5d8fca836`): only session packets are merged, the length is checked against the PPPoE header rather than the GRO offset and capped at `0xffff`, and the packet is segmented without `NETIF_F_GSO_SOFTWARE`. From openwrt-ax3200 `009e2f2b61`; drop `650` and `984` on a kernel that has `55a5d8fca836` |
| `target/linux/ramips/patches-6.12/985-*.patch` … `987-*.patch` (new, 2026-11-29) | Flowtable fixes of Linux mainline, from openwrt-ax3200 `3498978777`: `985` (`d9d7b489416d`) clears the MAXACK flag of a TCP connection that leaves the fast path, whose conntrack would otherwise reject its RST; `986` (`fdbaf5163331`) adds the CLOSING state (a FIN or RST flow stays in the software flowtable without going through the slow path again, its hardware entry goes at the next GC pass, a SYN on it tears it down; `NF_FLOW_CLOSING` at the end of `enum nf_flow_flags`, `nf_ct_refresh()` with the skb argument of 6.12); `987` (`baa3c65435fb`) adjusts the checksum when the fast path pops a VLAN or PPPoE header (`skb_pull_rcsum`). Not taken: `edd51a233438` (6.12 direct-xmit flows keep no dst) and the 6.12.113–116 flowtable fixes (they change the exported `__nf_ct_refresh_acct()` and the flag order; wait for 25.12.7). Drop each when the kernel has its commit |
| `package/network/config/netifd/patches/0001-*.patch` … `0006-*.patch` (new, 2026-11-29) | Six netifd commits of 2026-10 backported from OpenWrt main, from openwrt-ax3200 `932916d06d`: on exit netifd sends SIGTERM to its helpers and waits for them and for a running hotplug call, a helper ends with the netifd that started it, and no helper starts during that wait. pppd then ends the PPPoE session with a Terminate-Request and PADT before a sysupgrade (an ISP with one session per login may otherwise refuse the next login until its timeout), and udhcpc and odhcp6c release their leases. `PKG_RELEASE` 3. Drop them when `openwrt-25.12` has the six commits (`1595cd7b25` first); openwrt-ax3200 submits that backport |
| `package/network/services/hostapd/patches/923-*.patch` (new, 2026-11-29) | Clears `WLAN_STA_PENDING_DEAUTH_CB` and `WLAN_STA_PENDING_DISASSOC_CB` where the callback runs, from the TX status or the two-second timeout, and where `ap_sta_clear_disconnect_timeouts()` cancels it, so a later TX status of the Deauth/Disassoc frame is ignored instead of running the callback again (a second removal from the driver, or the removal of a new association). Cherry-pick of OpenWrt main `e8e130a85f50` (Felix Fietkau), from openwrt-ax3200 `f22129b8b0`; the first `9xx` patch of this build. `PKG_RELEASE` 7. Drop it when the hostapd of the build has it |
| `feeds-patches/packages/0004-https-dns-proxy-update-to-2026.10.19.patch` (new, 2026-11-29) | https-dns-proxy 2026.05.06 → 2026.10.19 (upstream HEAD `e83e0b6118`): `63c49b4` allocates the poller's socket watchers on demand, so the proxies no longer exit every few seconds while the WAN is down (the old version: 50 exits in 3.5 minutes of a 7-minute outage on the sibling build's PPPoE bench). Applies after `0001`; the options of the init script are unchanged. From openwrt-ax3200 `e310b7e738` (their `0003`). Drop it when the packages feed of the build has 2026.10.19 |
| `feeds-patches/packages/0005-https-dns-proxy-keep-the-DoH-servers-of-dnsmasq-across-a-reboot.patch` (new, 2026-12-07) | `https-dns-proxy` (`PKG_RELEASE` 2 on top of `0004`): on a reboot the service ran its usual stop, which restored and committed the dnsmasq settings from before DoH, so the next boot sent every query to the ISP's DNS from the moment the WAN came up until the proxies ran (about 9 s on the router of openwrt-ax3200). The init script's own `shutdown()` leaves the dnsmasq settings alone while the service is enabled; a disabled service is stopped and restored as before. Three new tests of the package (135 pass). From openwrt-ax3200 `bd44a64db8` (their `0005`), submitted as [mossdef-org/https-dns-proxy#16](https://github.com/mossdef-org/https-dns-proxy/pull/16). Drop it when the feed of the build has the fix |
| `tests/qemu/bench.sh` | QEMU bench: the malta/le image with `-cpu 24KEc -m 64`, the root file system on a virtual disk, the serial console and the QEMU monitor on sockets (`con` for a `--hook`, `silent-<check>.txt` when the router stops answering after a load), the WAN card in PCI slot `0x14` with its own IRQ (two cards on one IRQ stall under load, [RESEARCH.md](RESEARCH.md#method-and-sources)), a LAN client and a WAN side (DHCP, DNS, PPPoE, L2TP LNS, WireGuard, an internet host) in network namespaces, and the checks of [TODO.md](TODO.md#build-and-qemu) including WAN L2TP on-demand startup both at run time and across a reboot, the firmware update check (the checker at idle, and with a test server on the internet host the check, the Overview notice, the download with size/SHA256/memory checks, no connection, and the release in the firmware version), WAN link watch (`a5v4-wan-watch` idle without a switch, 5 s confirmation at 10 s ignoring 3 s short drops and restarting once on a two-poll drop, steady up with no restart, DHCP lease recovery on a new range with `wan6` restart and syslog entry, disabled option and control case keeping the stale lease, PPPoE and L2TP recovery after a link flap, and restoration to idle), watchcat (off without a rule, its LuCI page in Russian, a rule starts it and its removal stops it), and Wi-Fi ACS (`acs_num_scans=1`, `acs_scan_duration=0`, `acs_scan_duration=300`, fixed channel ignoring the options, first-boot presets in `77_wireless` and PA all-channel scan, one-time migration in `99-a5v4-defaults`, LuCI `wireless.js` / `base.ru.lmo` checks, `DE` 36–48 avoiding 149–173, and `AM` all-DFS handling) |
| `package/a5v4/luci-app-fwupdate/` (new) | Firmware updates from LuCI, after the package of openwrt-ax3200 without the restore of the user's packages (the image has no package manager), [RESEARCH.md section 17](RESEARCH.md#17-firmware-updates-from-luci). `/usr/libexec/fwupdate check` reads `release.json` of the latest GitHub release of the repository named in `/etc/a5v4_release` (or of the hidden option `fwupdate.settings.url`, for a test server) and writes `/tmp/fwupdate/status.json`; `download` drops the clean page cache (`sync`, `1` into `/proc/sys/vm/drop_caches`, as `sysupgrade` does), waits up to 60 s for `MemAvailable` to count the freed pages, and puts the image into `/tmp/fwupdate` if `MemAvailable` covers it and 6 MiB; checks its size and SHA256, `ubus call system validate_firmware_image` and `sysupgrade -T`. Both use `curl` (`--proto-redir =https` for GitHub; exit code 2 for no connection, `http <code>` for an HTTP error) instead of `uclient-fetch`. The checker `fwupdate-daemon` runs under procd: a minute after it starts (a few minutes after boot) and then every `interval` hours (passed as its argument, so that procd restarts it on a change), three tries a minute apart without a connection, then hourly. The rpcd ucode plugin `luci.fwupdate` (`status`, `notice`, `check`, `download`, `discard`, `upgrade`, `skip`), the page *System → Archer A5 v4 / C50 v4 build updates* and the notice on the Overview page (`view/status/include/05_fwupdate.js`, the call `notice`, which reads only the status file unless a newer release is out); English in the sources, Russian in `po/ru`. Depends on LuCI's includes of the Overview, `validate_firmware_image` and `sysupgrade -T` ([3.6](#36-re-validate-every-assumption-of-this-build)) |
| `.github/workflows/build-a5v4.yml` (new) | The release workflow, after `build-ax3200.yml` of openwrt-ax3200: `workflow_dispatch` only (the tag, empty for the next `v<version>-a5v4-r<N>`; pre-release; the update method `auto`, `reset` or `manual` with notes in English and Russian and a link; the runner image), the build in the container (`docker/run.sh ./build.sh --ccache` with `A5V4_RELEASE` and `A5V4_REPO`), `dl/` and `.ccache` cached, the log as an artifact on failure. It publishes the image, the manifest, `size-report.txt`, the buildinfo files, `release.json` and their `sha256sums`, with a build provenance attestation (`actions/attest`) and release notes that start with the download link. Depends on the file names of `bin/targets/ramips/mt76x8/` |
| `.github/scripts/a5v4-release-json.py` (new) | Writes `release.json` for the update check: the tag (`v<version>-a5v4-r<N>`), the image with its URL, SHA256 and size, and the last 20 releases with their changes (`git log --first-parent` since the previous tag) and update method, carried over from the `release.json` of the previous release |
| `README.ru.md`, `TODO.md`, `UPGRADING.md`, `RESEARCH.md` | Documentation |
| `BUILDING.md`, `BUILDING.ru.md` (new) | Build instructions for people who build the firmware themselves, in English and Russian (after openwrt-ax3200): only the steps that work: the requirements, the build, the check in QEMU, changing the configuration, releases with GitHub Actions and checking a download. Update both with `build.sh`, `docker/`, `tests/qemu/bench.sh` or the build files |
| `AGENTS.md`, `CLAUDE.md` | Guidance for coding agents; `CLAUDE.md` only imports `AGENTS.md` for Claude Code |

**Edits of upstream files** (possible conflict points):

| File | Change |
|---|---|
| `README.md` | Replaced: the README of this build for users, in English, with the language switch (`README.ru.md` in Russian, after the README of openwrt-ax3200): the installation from the stock firmware (TFTP recovery) and from OpenWrt, updates, the backup, the changes with their measurements, what the build leaves out, flash and RAM, the setup (PPPoE, L2TP, WISP, WireGuard and AmneziaWG, DoH, IPTV) and the packages. Its numbers, LuCI paths and commands follow `RESEARCH.md` and the image: update both READMEs with them |
| `.gitignore` | `/files` removed: the build's `files/` (copied into the image) is tracked; `/files/etc/a5v4_release` added: `build.sh` writes it for every build |
| `.github/ISSUE_TEMPLATE/bug-report.yml`, `config.yml` | Replaced, after openwrt-ax3200: OpenWrt's form (which asks to confirm that the report is not about a fork) by a short one for this build: the description, the release, the model, how it was installed. The links lead to the OpenWrt wiki page of the device, the documentation and the community |
| `target/linux/ramips/files/drivers/net/ethernet/ralink/esw_rt3050.c` | The ports that `mediatek,portmap` leaves out of the LAN (the WAN port) stay disabled from a reset of the switch until userspace applies a configuration (`wan_isolated`, `esw_apply_user_config()`); before, the empty configuration bridged WAN and LAN from the probe until preinit and netifd configured the switch. Conflicts when upstream edits `esw_hw_init()`, `esw_set_port_bool()` or the ops of the driver; drop it once upstream isolates the WAN port itself |
| `target/linux/ramips/files/drivers/net/ethernet/ralink/mtk_eth_soc.c`, `mtk_eth_soc.h`, `ethtool.c` | `ethtool -C` for the frame engine: `rx-usecs`/`rx-frames` and `tx-usecs`/`tx-frames` set the delay interrupt (`FE_REG_DLY_INT_CFG`, the time in steps of 20 µs), and NAPI then enables the delay interrupt of that direction in place of its done interrupt; the interrupt handler masks the interrupts before `napi_schedule_prep()`, so they cannot stay asserted while NAPI is disabled; the default `FE_DLY_INT_DEFAULT` is 200 µs or 16 frames received and 200 µs or 32 sent since 2026-11-07, 0 is the old behaviour (2026-11-06, [RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)). Conflicts when upstream edits `fe_handle_irq()`, `fe_poll()`, `fe_hw_init()`, `fe_open()` or `fe_stop()`; drop it if the target moves to the mainline `mtk_eth_soc`, which moderates its interrupts itself |
| `toolchain/gcc/Config.version`, `toolchain/gcc/common.mk`, `toolchain/gcc/patches-1[345].x/` | GCC 15 updated to 15.3.0 by three commits of OpenWrt main, cherry-picked with `-x`: `d8458334a7` (drop `110-Fix-MIPS-PR-84790.patch`), `59c07e6053` (disable the TM clone registry with a configure option instead of a patch), `97424f9c86` (15.3.0). Then two fixes of the ext-dce pass that main took after 15.3.0 (2026-12-03), also with `-x`: `da1e6d9daf` (`004`, PR127367) and `15863887fd` (`001`, PR126426). `a5v4.config` selects GCC 15 (`CONFIG_TOOLCHAINOPTS`, `CONFIG_GCC_USE_VERSION_15`). Conflicts when 25.12 changes GCC itself; drop the five commits once the series builds by default a GCC with these fixes (15.3.0 with `001` and `004`, or 15.4.0) |
| `package/kernel/mt76/Makefile` | `PKG_RELEASE` 4 instead of upstream's 3, so that the packages with the `03xx` patches differ from the official ones. Conflicts when upstream updates mt76; take upstream's version and set `PKG_RELEASE` one higher |
| `package/kernel/mac80211/Makefile` | Kconfig `PACKAGE_MAC80211_ENABLE`, `_COUNTRY`, `_SSID`, `_ENCRYPTION`, `_PASSWORD` (remittor, ported from openwrt-ax3200 `5b3ea79096`); `a5v4.config` sets Wi-Fi on, country PA, `psk2+ccmp` and the password `12345678`. Conflicts when upstream edits the config block of `kmod-mac80211` |
| `package/base-files/Makefile` | Substitutes these options into `77_wireless` and lists them in `PKG_CONFIG_DEPENDS` (openwrt-ax3200 `5b3ea79096`, `75f48c71a9`), so that a changed default rebuilds `base-files` |
| `package/base-files/files/etc/uci-defaults/77_wireless` (new in the tree, from the same commits) | On the first boot: both radios and their access points on, the country, per band 2.4 GHz on channel 1 with `HT20` (`channels '1-11'`, `acs_chan_bias '1:0.6 6:0.6 11:0.6'`, `acs_num_scans=2`) and 5 GHz on channel 36 with `VHT80` (`acs_exclude_dfs '1'`, `acs_num_scans=1`, `min_tx_power=15`), SSID `<board>-<band>-<radio><4 hex digits of the MAC>`, the password of the seed: WPA2 on 2.4 GHz, WPA2/WPA3 mixed mode (`sae-mixed`) on 5 GHz where `hostapd -vsae` reports SAE (`wpad-basic-mbedtls`). Skipped when `default_radio$num.key` is already set, so sysupgrade keeps existing wireless configs |
| `feeds-patches/luci/0001-luci-mod-network-add-acs_exclude_dfs-option.patch` (2026-11-26) | The upstream commit `0ffd555907` of `openwrt-25.12` (openwrt/luci#9295, submitted by this build), as is: *Exclude DFS channels*, a flag for `acs_exclude_dfs` under *General Setup* of a 5 GHz radio while `Channel` is `auto`. Drop it once the LuCI feed of the build is at or past `0ffd555907` (1.3) |
| `feeds-patches/luci/0002-luci-mod-network-channels-12-13-checkbox-keep-the-DF.patch` (2026-11-19, reworked 2026-11-26) | On top of `0001`: *Include channels 12 and 13 in automatic channel selection* (2.4 GHz with `auto`, toggles `channels` between `'1-13'` and `'1-11'`, shows a custom list read only); `retain = true` on both fields, so that saving a radio with a fixed channel keeps the presets of `77_wireless`; Russian strings of both in `modules/luci-base/po/ru/base.po`. Check `CBIWifiFrequencyValue` (`[htmode, band, channel]`) and the `.po` context on LuCI feed updates |
| `feeds-patches/packages/0001-https-dns-proxy-keep-the-backup-of-an-empty-dnsmasq-server-list.patch` (new) | https-dns-proxy backs up the server list of dnsmasq once, as one empty entry when dnsmasq has none (the default); the next start took that entry for a missing backup and backed up the proxy addresses, so stopping or disabling DoH put them back into dnsmasq. The fix tests that the backup exists, as the restore does ([RESEARCH.md section 14](RESEARCH.md#14-encrypted-dns-doh)). `build.sh` applies it after `feeds update`; it stops the build when it no longer applies. Upstream master (2026.05.06-r1) still has the bug |
| `feeds-patches/packages/0002-xl2tpd-build-as-C17.patch` (new) | Adds `TARGET_CFLAGS += -std=gnu17` to `feeds/packages/net/xl2tpd/Makefile` so xl2tpd 1.3.18 builds under GCC 15 (whose default is C23). Drop once `xl2tpd` builds with GCC 15 as is |
| `feeds-patches/packages/0003-xl2tpd-do-not-start-at-boot.patch` (new) | Adds `boot() { return 0; }` to `feeds/packages/net/xl2tpd/files/xl2tpd.init` so `xl2tpd` is not kept in RAM at boot when L2TP is not configured (`/lib/netifd/proto/l2tp.sh` starts it on demand); an LNS server needs `/etc/init.d/xl2tpd start` in `/etc/rc.local` |
| `feeds.conf.default` | The feed `amneziawg` ([awg-openwrt](https://github.com/Slava-Shchipunov/awg-openwrt)) pinned to a commit: `kmod-amneziawg`, `amneziawg-tools`, `luci-proto-amneziawg` ([RESEARCH.md section 13](RESEARCH.md#13-vpn-wireguard-and-amneziawg)). Conflicts when upstream edits the feed list |
| `package/kernel/linux/modules/netsupport.mk` | `kmod-wireguard`, `kmod-l2tp` and `kmod-pppol2tp` without `AUTOLOAD`: `wireguard` loads when netifd creates the interface (`rtnl-link-wireguard`), and `l2tp_ppp`/`l2tp_core` load via `net-pf-24-proto-1` when `xl2tpd` opens a PPPoL2TP socket, not at boot. Conflicts when upstream edits `KernelPackage/wireguard`, `KernelPackage/l2tp` or `KernelPackage/pppol2tp` |
| `package/system/ca-certificates/` | Cherry-picked `4a686570eb` (`openwrt-25.12`): blacklists "emSign ECC Root CA - G3" (PR #26066). The 25.12.7 merge brings it again |
| `toolchain/musl/patches/008-regex-avoid-int-overflow-in-regcomp.patch` | Cherry-picked `1684a761a3` (`openwrt-25.12`): fixes multiple integer overflows in `regcomp` (CVE-2026-107891, PR #26165). The 25.12.7 merge brings it again |
| `package/network/services/dnsmasq/` | Cherry-picked `514fad5218`, `11548fa6eb` and `dfee17e0a4` (`openwrt-25.12`): upstream fixes for O(N²) host-file loading and `SIGHUP` reload slowdown in dnsmasq 2.93 (PR #25998), then thirteen fixes of upstream dnsmasq (PR #26124, #26966; CVE-2026-93006 to 93009 and 93011, CNVD-C-2026-590208): a double free and out-of-bounds reads and writes in the block data, DNS name and DHCPv6 FQDN code, the upstream query ID disclosed in an error reply, unchecked DHCPv4 hostnames in `DNSMASQ_SUPPLIED_HOSTNAME`, TFTP path escape and caching, many simultaneous TCP connections, and the caching of records other than addresses that one of them broke (`015`). Patches `001`–`015`; the 25.12.7 merge brings them again, dnsmasq 2.94 drops them |
| `package/libs/mbedtls/` | Cherry-picked `fed79f986e` (`openwrt-25.12`): update to 3.6.8 with the fixes of TLS 1.2 and 1.3 (CVE-2026-93843, 115491, 93831, 116375, 115490, 116462, 90469; PR #27187), and the patch for GCC 14 dropped (fixed in 3.6.6). In the image only libcurl (https-dns-proxy) uses its TLS, as a client. The 25.12.7 merge brings it again |
| `package/utils/busybox/patches/010-*.patch` … `017-*.patch`, `101-*.patch` (new, 2026-12-07), `201-*.patch` and `530-*.patch` refreshed, `PKG_RELEASE` 7 | The busybox fixes of OpenWrt main `7685ee42dc` (PR #27191, for 1.38.0) on 1.37.0: udhcpc and udhcpc6 crash on a packet with a short `tot_len` (CVE-2026-88833), `dname_dec()` and option 119, `nslookup` reads past short TXT and SOA records, `tar` hardlinks through a symlink out of the target directory (CVE-2026-108119) and `..` names, `tar -v` control characters, `awk` reads past the program text, and `101` for the `\0` escapes that `017` broke. `014` and `015` are adapted (1.37.0 still has `strip_unsafe_prefix()` and lacks a comment that `014` replaces); the others refreshed for offsets. Checked with a native build of 1.37.0 with all patches: the awk and tar tests of busybox pass as before, plus the new symlink and hardlink test of tar. `openwrt-25.12` stays on 1.37.0 without them: drop them when the busybox of the build has the fixes (1.38.0 with these patches, or a backport to 25.12) |
| `package/libs/libubox/Makefile` | Cherry-picked `6c57f7cd04` (`openwrt-25.12`): update to Git `openwrt-25.12` (2026-11-03), fixes out-of-bounds read in `blobmsg_json` on non-extended attributes (PR #26429). The 25.12.7 merge brings it again |
| `package/network/services/uhttpd/` | Cherry-picked `5c334c12e2` and `d4cb702258` (`openwrt-25.12`): update to Git HEAD (2026-10-19, 2026-11-05): non-TLS/ucode build fixes, buffered request parsing, script slot release on early close and `-W`/`max_requests_per_source` (GHSA-788h-w5m4-j5xv, GHSA-p2hf-3hpj-hfpc). The 25.12.7 merge brings them again |
| `package/network/config/wifi-scripts/` | Cherry-picked `29bc851e50`, `4522c07608`, `e46e210884`, `2ab43560b1` and `a5349c0234` (`openwrt-25.12`): the MAC address lookup in `utils.uc` reads the right file; the antennas are set only when their configuration changes, so a Wi-Fi reload no longer logs "command failed: Not supported (-122)" (mac80211 refuses the call on a running radio; the first start of the 2.4 GHz radio still logs it, since mt7603 has no antenna setting); the mesh probe runs `wpa_supplicant` only when it exists; an undeclared variable no longer makes netifd skip the wireless configuration of a reload when a service adds a `wifi-device`. The 25.12.7 merge brings them again |
| `package/network/services/ppp/` | Updated to 2.5.5 from OpenWrt main, from openwrt-ax3200 `b30c1b59ae`: `PKG_VERSION` 2.5.5, the release tarball from `download.samba.org` instead of the git checkout, the patches as main refreshed them, the GCC 15 patches `000`/`001` and the own `501`/`502` dropped (the release fixes them), PPPoA with ppp's own ATM parsers instead of `libatm`, and no ujail (pppd keeps running as root with the credentials on its command line, as in 25.12). Then `10005f1b6e`: `files/ppp.sh` quotes the `reqprefix` and `ip6table` values passed to pppd (a value with whitespace became stray arguments, pppd printed its usage and exited with `EXIT_OPTION_ERROR`, which netifd treats as terminal, so the interface stayed down) and warns about extra `reqprefix` words; `d428012732`: `files/lib/netifd/ppp6-up` adds no `<iface>_6` when an enabled `dhcpv6` interface on `@<iface>` or the PPP device exists (two `odhcp6c` on one device: the second cannot register its ubus object and netifd restarts it about five times a second). `PKG_RELEASE` 3. Conflicts when upstream changes ppp |
| `package/network/services/hostapd/src/src/ap/ucode.c` | `iface.set_bss_order()` checks `ucv_resource_data()` for NULL before it dereferences the BSS: a reload whose BSS list held an already freed hostapd_data crashed hostapd with SIGSEGV and took every BSS of both radios down until netifd restarted Wi-Fi. The fix (OpenWrt main, PR #26635, from openwrt-ax3200 `9660680a22`) returns null for such an entry, so the reload logs "Failed to update BSS order" and restarts only that radio. Conflicts when upstream changes `set_bss_order()` |
| `package/network/config/wifi-scripts/files-ucode/usr/share/ucode/wifi/hostapd.uc` | Deletes `acs_exclude_dfs` when `htmode` is `VHT160`, `HE160`, `EHT160` or `EHT320`: no country of wireless-regdb has both a DFS-free and a DFS 160 MHz block, so the option either did nothing or left ACS without a usable channel. The radios here go up to 80 MHz, so it changes nothing on this router; taken from openwrt-ax3200 (`9a2c126844`) to keep the two builds alike. `PKG_RELEASE` 2. Conflicts when wifi-scripts changes `generate()` |

### 1.2. Planned changes

Changes decided but not yet in the tree ([TODO.md](TODO.md)). When one lands, move it to the tables of 1.1 with its exact files.

None at the moment: the release workflow landed on 2026-11-17 (1.1).

### 1.3. Patches shared with openwrt-ax3200

The two builds carry copies of each other's patches. What matters for a shared patch is who submitted it upstream: that build follows its upstream state, and the other one takes the state from there. This build records its submissions in `upstream-tracking.md` outside the repository and in the table of [AGENTS.md](AGENTS.md#upstream-contributions); openwrt-ax3200 reads them there, so note in detail how upstream took a patch, above all when it took it in another form. A patch neither build submitted (a fix of others, a commit of a newer kernel or of OpenWrt main) is checked by each build on its own.

Check this table on every update, minor or major. When a patch moves upstream (merged, or reworked in review), replace the copy with the upstream version:
* take the newer package, feed or kernel revision that has it, or cherry-pick the upstream commit;
* drop the own patch;
* adapt what depends on it: defaults in `77_wireless` and `99-a5v4-defaults`, the bench, README.

The upstream version can behave differently, so compare the behaviour, not only whether it applies. Example: openwrt/luci#9295 went in as *Exclude DFS channels*, the inverse of the checkbox this build carries. Cherry-picks of `openwrt-25.12` are not listed: they leave with the next minor release (2.2).

| Patch here | Submitted upstream by | Upstream (2026-11-26) | When replacing |
|---|---|---|---|
| `feeds-patches/luci/0001-*.patch` (DFS option) | this build: [openwrt/luci#9295](https://github.com/openwrt/luci/pull/9295) | In LuCI master since 2026-11-23 (`8cbf099781`) and in `openwrt-25.12` since 2026-11-26 (`0ffd555907`), as a plain *Exclude DFS channels* flag. Since 2026-11-26 `0001` is that commit, replacing the inverted *Include DFS channels* of this build | Drop `0001` once the LuCI feed is at or past `0ffd555907`; `0002` keeps `retain` on the field and the checkbox of channels 12–13 |
| `feeds-patches/packages/0001-*.patch` (https-dns-proxy) | this build: openwrt/packages#31416, closed in favour of the same fix by others in [mossdef-org/https-dns-proxy#13](https://github.com/mossdef-org/https-dns-proxy/pull/13) | Waiting in the package's own repository | Drop it with the package version that has the fix |
| mt76 `0334` | this build: [openwrt/mt76#1191](https://github.com/openwrt/mt76/pull/1191) | Open | Drop it once the mt76 of the build has it (2.2) |
| `feeds-patches/packages/0003-*.patch` (xl2tpd not started at boot), hostapd `471`, `472` | not submitted (`471` has nothing to apply to in main, which dropped `470`) | — | On a new series check `470` first (3.6) |
| `feeds-patches/packages/0002-*.patch` (xl2tpd as C17) | neither build: fixed by others as xl2tpd 1.3.20 ([openwrt/packages#31377](https://github.com/openwrt/packages/pull/31377)) | In packages master since 2026-11-21; not in `openwrt-25.12`, whose default GCC 14 does not need it | Drop it once the packages feed of the build has 1.3.19 or newer; check L2TP on the QEMU bench |
| `target/linux/ramips/patches-6.12/978-*.patch` (`pskb_expand_head()` without `BUG()`) | neither build: net-next `c7d8bc3dd511` | Not marked for stable, so not in 6.12 | Drop it on a kernel that has the commit (`make target/linux/refresh` reports it as already applied) |
| `target/linux/ramips/patches-6.12/979-*.patch` … `987-*.patch` (ppp, pppoe and flowtable backports; `984` changes `650`), shared with openwrt-ax3200 (`ce9b12a1f3`, `009e2f2b61`, `3498978777`) | neither build: Linux mainline (`e7b01bc0202a`, `b5b8c81836e2`, `1e860f42f41c`, `406bf2dc8d6d`, `ff393252f99f`, `55a5d8fca836`, `d9d7b489416d`, `fdbaf5163331`, `baa3c65435fb`) | In Linux mainline (the flowtable TCP fixes from 6.14, the PPPoE GRO version in v7.2); none in stable 6.12.112 | Drop each on a kernel that has its commit; `984` together with `650` on `55a5d8fca836` |
| `package/network/config/netifd/patches/0001-*.patch` … `0006-*.patch` (pppd ends its session when netifd stops), shared with openwrt-ax3200 (`932916d06d`) | openwrt-ax3200: a backport of six netifd commits of 2026-10 to `openwrt-25.12`, decided on 2026-11-28 and not submitted yet | Not in `openwrt-25.12` (its netifd is of 2026-02-26) | Drop them when the netifd of the build has `1595cd7b25` and the five commits after it; check a PPPoE sysupgrade on the QEMU bench |
| hostapd `923` (Deauth/Disassoc TX status after its callback), shared with openwrt-ax3200 (`f22129b8b0`) | neither build: OpenWrt main `e8e130a85f50` (Felix Fietkau) | In OpenWrt main; not in `openwrt-25.12` | Drop it when the hostapd of the build has the commit |
| `package/network/services/hostapd/src/src/ap/ucode.c` (`set_bss_order()` on a BSS that is gone), shared with openwrt-ax3200 (`9660680a22`) | neither build: OpenWrt main (PR #26635, Christopher Griffin) | In OpenWrt main; not in `openwrt-25.12` | Drop the edit when the hostapd of the build has the commit |
| `package/network/config/wifi-scripts/files-ucode/usr/share/ucode/wifi/hostapd.uc` (`acs_exclude_dfs` dropped at 160 and 320 MHz), shared with openwrt-ax3200 (`9a2c126844`) | not submitted: a fix of openwrt-ax3200 | — | Drop it when wifi-scripts has it; the radios here stay at 80 MHz, so it changes nothing on this router |
| `feeds-patches/packages/0004-*.patch` (https-dns-proxy 2026.10.19), shared with openwrt-ax3200 (`e310b7e738`) | neither build: the package's upstream (`63c49b4`) | Waiting in the package's repository; the feed has 2026.05.06 | Drop it with the package version that has the fix; check the WAN outage on the QEMU bench |
| `feeds-patches/packages/0005-*.patch` (https-dns-proxy keeps the DoH servers of dnsmasq across a reboot), shared with openwrt-ax3200 (`bd44a64db8`) | openwrt-ax3200: [mossdef-org/https-dns-proxy#16](https://github.com/mossdef-org/https-dns-proxy/pull/16), 2026-12-07, with a test of the package | Waiting in the package's repository | Drop it once the feed of the build has the fix |
| GCC 15.3.0 (`d8458334a7`, `59c07e6053`, `97424f9c86` of OpenWrt main; the ext-dce fixes `da1e6d9daf` and `15863887fd` of main only in this build, since 2026-12-03) | neither build: OpenWrt main | Not in `openwrt-25.12` | Drop the five commits on a series whose default GCC has the ext-dce fixes (15.3.0 with `001` and `004`, or 15.4.0), with the GCC options of the seed (3.6, item 2) |
| Default Wi-Fi settings at build time (`PACKAGE_MAC80211_*` in `package/kernel/mac80211/Makefile`, `77_wireless`, `PKG_CONFIG_DEPENDS` of base-files; openwrt-ax3200 `5b3ea79096`, `75f48c71a9`) | not submitted: a feature of the tree openwrt-ax3200 is based on | — | Port it again on a new series; if OpenWrt gains build-time Wi-Fi defaults, move the seed to them |

None of the patches openwrt-ax3200 submitted upstream (PPPoE, uclient, DDNS, bridger, the PPE accounting) is in this build.

---

## 2. Minor Release (e.g. 25.12.6 → 25.12.7)

Expected effort: **few conflicts**, at the edits of 1.1 and 1.2. A simulation on 2026-10-31 merged `upstream/openwrt-25.12` (25 commits after `v25.12.6`) into the branch without conflicts; the branch held only the documentation then.

Below, `NEW=25.12.7` and `OLD=25.12.6`.

Before the merge, look at what openwrt-ax3200 has taken since the last check ([appendix D](#appendix-d-changes-of-openwrt-ax3200)): fixes of `openwrt-25.12` that it cherry-picked may still be missing here.

### 2.1. Preview the merge (does not change anything)

```bash
git fetch upstream --tags
git merge-tree --write-tree --name-only HEAD v$NEW
echo $?        # 0 = clean merge; 1 = conflicts, the conflicted files are listed after the first line
```

### 2.2. Merge the new tag

The branch is published, so merge instead of rebasing:

```bash
git switch a5v4-25.12
git tag backup/pre-v$NEW                                   # local safety point
git merge --no-ff v$NEW -m "Merge tag 'v$NEW' into a5v4-25.12"
```

Merge release tags, not the branch head: a tag is what OpenWrt built and tested as a whole. The build does not depend on the official kmods, so a fix of `openwrt-25.12` that should not wait for the next release can be taken with `git cherry-pick -x` in between; list it in [TODO.md](TODO.md) until the release brings it.

If a conflict happens anyway:

* `README.md` — keep ours (`git checkout --ours README.md`); upstream only has the generic OpenWrt README.
* Makefiles / scripts — keep both changes: take upstream's version and re-apply the fork's lines (see [1.1](#11-this-builds-commits)).
* `package/kernel/mt76/Makefile` — take upstream's version and set `PKG_RELEASE` one higher than upstream's, so the packages with our `03xx` patches differ from the official ones.
* `git add <file>` for each resolved file, then `git commit`.

If the new release changed `package/kernel/mt76` (a new Git HEAD or more fixes cherry-picked), drop the `package/kernel/mt76/patches/03xx-*.patch` that it now contains: compare their `Subject:` lines with the new upstream patches (subjects may be wrapped over two lines) and, after a Git HEAD update, check with `git -C <mt76 clone> merge-base --is-ancestor <commit> <new PKG_SOURCE_VERSION>` (each `03xx` patch names its upstream commit). Then run `make package/kernel/mt76/{clean,compile} V=s` and make sure every remaining `03xx` patch still applies.

Check the version: `grep -nF '$(VERSION_NUMBER),$(VERSION_NUMBER),' include/version.mk` must show the new version number.

### 2.3. Update the feeds

The release commit pins new feed revisions in `feeds.conf.default`:

```bash
./scripts/feeds update -a
./scripts/feeds install -a
```

A new feed revision can change travelmate, https-dns-proxy or the LuCI apps; check their dependencies (e.g. travelmate's `curl` and `ca-bundle`) against [RESEARCH.md section 10](RESEARCH.md#10-what-the-image-leaves-out).

Then go through the patches shared with openwrt-ax3200 ([1.3](#13-patches-shared-with-openwrt-ax3200)) and the feed patches of the build (`feeds-patches/`): a new feed revision may carry one of them in its upstream form.

### 2.4. Re-validate the seed configuration

```bash
cp a5v4.config .config && make defconfig
./scripts/diffconfig.sh > /tmp/a5v4.config.new
diff a5v4.config /tmp/a5v4.config.new
```

No output means nothing changed. Otherwise review the difference (renamed/removed packages or options, a package the image left out coming back as a dependency), then `cp /tmp/a5v4.config.new a5v4.config`. Never edit the seed by hand.

### 2.5. Build and check the kernel configuration

```bash
docker/run.sh ./build.sh --ccache       # in the build container; ./build.sh alone on a prepared host
```

A kernel version bump can rename or drop options of the kernel fragment, and OpenWrt's own options win over it. `build.sh` stops when a line of the fragment is not in the final configuration (the QEMU build only warns: malta lacks the LEDs and the USB PHY of the router). New options without a value stop the kernel build (`syncconfig`); list them all at once with `make ARCH=mips listnewconfig` in the kernel tree and set them in the fragment. Then:

```bash
C=$(ls build_dir/target-mipsel_24kc_musl/linux-ramips_mt76x8/linux-*/.config)
grep -E '^(# )?CONFIG_(IPV6|NF_TABLES_INET|IP_MROUTE|IPV6_MROUTE)[= ]' "$C"   # IPv6 and inet tables on, multicast routing off (no IPTV)
```

If a kernel patch no longer applies after a kernel version bump, refresh it with `make target/linux/refresh` and review the result. If the image grew past `IMAGE_SIZE` (7616 KiB), the build fails in `check-size`. `build.sh` also stops when a module of the image needs a symbol that `TRIM_UNUSED_KSYMS` dropped. Regenerate the whitelist from both builds (each writes the symbols its modules need, even when the check fails) and build again:

```bash
docker/run.sh ./build.sh --ccache; docker/run.sh ./build.sh --qemu --ccache
sort -u bin/targets/ramips/mt76x8/kernel-symbols.txt bin/targets/malta/le/kernel-symbols.txt > a5v4-ksyms.txt
```

### 2.6. Run the QEMU bench and check the budget

```bash
docker/run.sh ./build.sh --qemu --ccache              # the same seed for malta/le
docker/run.sh --bench tests/qemu/bench.sh             # results in tmp/qemu-bench/results.txt
docker/run.sh --bench tests/qemu/bench.sh --official  # the official malta/le image, for comparison
```

All checks must pass (see [TODO.md](TODO.md#build-and-qemu) for those not automated yet). Then compare the sizes with the previous release ([Appendix B](#appendix-b-flash-and-ram-budget-check)) and explain any growth in the merge commit or the release notes.

### 2.7. Flash and verify on the device

Only with a full flash dump of the unit (every partition of [RESEARCH.md section 1](RESEARCH.md#1-hardware-flash-layout-and-installation)):

```bash
# on the router
sysupgrade -T /tmp/<file>-tplink_archer-c50-v4-squashfs-sysupgrade.bin   # dry run
sysupgrade    /tmp/<file>-tplink_archer-c50-v4-squashfs-sysupgrade.bin
```

Then run the checks from [Appendix C](#appendix-c-on-device-verification).

### 2.8. Update the documentation and publish

```bash
grep -rn "$OLD" README.md README.ru.md UPGRADING.md RESEARCH.md TODO.md   # version numbers, kernel version
# edit, then:
git add -A && git commit -m "docs: update to OpenWrt $NEW"
git push origin a5v4-25.12
git tag -d backup/pre-v$NEW
```

Then build and publish the release with the workflow (*Actions → Build Archer A5 v4 / C50 v4 firmware → Run workflow*, [BUILDING.md](BUILDING.md#github-actions)); the tag is `v$NEW-a5v4-r1`.

---

## 3. Major Release (e.g. 25.12 → 26.xx)

### 3.1. Do not merge the new series into `a5v4-25.12`

The stable branches and `main` of OpenWrt diverge (backports, version bumps); merging a new series into the old branch gives conflicts in hundreds of files that have nothing to do with this fork (the AX3200 build counted 1093). Upstream never merges these branches either. Instead, a new branch is created from the new release tag and the fork's commits are ported on top of it.

### 3.2. Create the branch

```bash
git fetch upstream --tags
git switch -c a5v4-26.xx v26.xx.0
```

### 3.3. Collect the commits to port

```bash
OLDBASE=v25.12.6
git log --reverse --no-merges --format='%h %an | %s' $OLDBASE..a5v4-25.12
```

Look at openwrt-ax3200 too ([appendix D](#appendix-d-changes-of-openwrt-ax3200)): it may already run on the new series with fixes this build needs.

### 3.4. Port this build's commits

```bash
git cherry-pick -x $(git log --reverse --no-merges --format=%h $OLDBASE..a5v4-25.12 -- . ':!LICENSE')
```

Skip the commits that the new series no longer needs (`git cherry-pick --skip`): the GCC 15.3.0 backport if the series has 15.3.0 or newer (keep the two ext-dce fixes unless its GCC has them), mt76 patches already in the new mt76. `LICENSE` comes with the initial commit: merge `origin/main` once more with `--allow-unrelated-histories`, or `git checkout a5v4-25.12 -- LICENSE`.

### 3.5. Known conflict points

| File | Resolution |
|---|---|
| `README.md` | Keep ours. |
| `package/kernel/mt76/Makefile` | Upstream's version, `PKG_RELEASE` one higher. |
| `toolchain/gcc/…` | Drop the GCC backport if the new series has the version; otherwise port it again. |
| `package/kernel/linux/modules/netsupport.mk`, `feeds.conf.default` | Drop the `AUTOLOAD` of `kmod-wireguard` again; keep the `amneziawg` feed line (a newer commit for a new kernel). |
| `package/kernel/mac80211/Makefile`, `package/base-files/Makefile`, `77_wireless` | Re-apply the Wi-Fi defaults. |
| `.gitignore` | Remove the `/files` line again, and add `/files/etc/a5v4_release`. |

During a cherry-pick: resolve, `git add <files>`, `git cherry-pick --continue`.

### 3.6. Re-validate every assumption of this build

A new series can change any of the underlying facts. Check each item before building:

1. **Device support:** `tplink_archer-c50-v4` still exists in `target/linux/ramips/image/mt76x8.mk` with `IMAGE_SIZE := 7616k`, the same `TPLINK_*` values and `IMAGES := sysupgrade.bin`, and the partitions of `mt7628an_tplink_8m-split-uboot.dtsi` are unchanged. OpenWrt lists 8/64 devices as not recommended; check the release notes that the series still builds images for them.
2. **Toolchain:** the default GCC version of the series. If it is 15.3.0 or newer, drop `CONFIG_TOOLCHAINOPTS` / `CONFIG_GCC_USE_VERSION_*` from the seed and the backport, except the two ext-dce fixes (patches `001` and `004` of `patches-15.x`) when its GCC does not have them yet (15.4.0 has them).
3. **Seed configuration:** run [2.4](#24-re-validate-the-seed-configuration); review renamed/removed packages, `KERNEL_*` options and the `small_flash` defaults of `config/Config-kernel.in` (`-Os`, no swap) and `config/Config-build.in` (no PIE).
4. **Kernel fragment and `TRIM_UNUSED_KSYMS`:** a new kernel version gets a new `config-<version>` of the target; check every line of the fragment ([2.5](#25-build-and-check-the-kernel-configuration)), regenerate the symbol whitelist, and check `dmesg` for `Unknown symbol` in QEMU and on the router. `target/linux/generic/hack-*/301-0[12]-…` (MIPS modules next to the kernel, without long calls) must still exist, or built-in modules become faster than loaded ones and the choice of [RESEARCH.md section 3](RESEARCH.md#3-size-of-the-kernel) has to be measured again.
5. **VPN modules and L2TP:** `KernelPackage/wireguard`, `KernelPackage/l2tp` and `KernelPackage/pppol2tp` in `netsupport.mk` (the build drops their `AUTOLOAD`), the `amneziawg` feed in `feeds.conf.default` (pinned; its module is built outside the kernel tree, so a newer commit may need new symbols in the whitelist, [2.5](#25-build-and-check-the-kernel-configuration)), that WireGuard and AmneziaWG still load only when a tunnel is created, that `/lib/netifd/proto/l2tp.sh` still starts `xl2tpd` itself (because patch `0003` makes `boot()` a no-op), and that `l2tp_ppp` still loads on demand through the socket alias `net-pf-24-proto-1` instead of at boot ([RESEARCH.md section 13](RESEARCH.md#13-vpn-wireguard-and-amneziawg)).
6. **MIPS16 and flags:** `CONFIG_USE_MIPS16` in `toolchain/Config.in` (`build.sh` turns it off) and `CPU_TYPE:=24kc` of the subtarget.
7. **mt76:** the new `PKG_SOURCE_VERSION`; drop the `03xx` patches it contains ([2.2](#22-merge-the-new-tag)), the own mt7603 sensitivity fix once `mt7603_false_cca_check()` starts from a sensitivity of 0. Re-check the selection of [RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master) against the new master. After flashing, repeat the power save and sensitivity tests.
8. **Wi-Fi supplicant:** the `wpad-basic-mbedtls` variant (WPA2/WPA3, 802.11r/w) still exists in `package/network/services/hostapd/Makefile` and reports SAE to `hostapd -vsae`, which `77_wireless` asks, and the drivers still allow a client and access points on one radio (`num_different_channels`, interface limits in `mt7603/init.c` and `mt76x02_util.c`).
9. **Default packages:** `DEFAULT_PACKAGES` in `include/target.mk` and `target/linux/ramips/mt76x8/target.mk` — a new default package (an HTTPS client, a package manager) has to be removed in the seed again.
10. **busybox:** `ntpd` with `FEATURE_NTPD_SERVER`, no `telnetd`, the applets the seed turns off (`brctl`, `mkswap`, `swapon`, `swapoff`, `taskset`) still unused by the scripts of the image (`hwclock` stays for `/etc/init.d/system`), and an `ip` applet that netifd's WireGuard handler accepts (`wireguard-tools` still depends on `+!BUSYBOX_CONFIG_IP:ip`).
11. **travelmate, DoH:** the dependencies of travelmate (`curl`, `ca-bundle`, the TLS backend of libcurl; the seed turns off zlib, FTP and `file://` of libcurl, which pulled in `zlib`, and travelmate's calls of `curl` must still need none of them; HTTP/2 with `libnghttp2` stays on for DoH). `dhcp_backup()` of the https-dns-proxy init, which `feeds-patches/packages/0001-…` changes (drop the patch once upstream tests that the backup exists), and the options of https-dns-proxy that the defaults script sets.
12. **Wi-Fi in the flowtable:** with software offloading fw4 still puts the devices of the zones into the flowtable (`resolve_offload_devices()` in `fw4.uc`), not the ports of `br-lan`, and `/etc/hotplug.d/iface/20-firewall` still reloads the firewall on `ifup`. Otherwise a recreated Wi-Fi interface drops out of the flowtable on kernels before 6.16, and the build needs the hotplug script of openwrt-ax3200 (`20-firewall-wifi`, [RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)). Verify: after `wifi down; wifi up`, `nft list flowtable inet fw4 ft` still lists `br-lan`.
13. **Defaults script:** the line `OPENWRT_RELEASE="…"` of `/usr/lib/os-release` (`package/base-files/files/usr/lib/os-release`), which it extends by the release, and still the source of the firmware version of LuCI's Overview (`ubus call system board`); the UCI options `99-a5v4-defaults` sets (`firewall` `flow_offloading` and `drop_invalid`, `dropbear` `Interface`, the stock policies `REJECT` of the defaults and of the WAN zone, `system.ntp.enable_server`, travelmate, `https-dns-proxy` `dnsmasq_config_update`, `force_dns` and `conn_loss_time`), and the `wireless` options of `77_wireless`.
14. **Decisions taken by measurement** ([TODO.md](TODO.md#checks-and-measurements)): the profile of the programs, the hardening options, `JUMP_LABEL`, GRO and threaded NAPI. A new kernel, compiler or mt76 can change their outcome; repeat the measurement when one of them changes.
15. **Budget:** [Appendix B](#appendix-b-flash-and-ram-budget-check) against the last release of the old series.
16. **SPI flash clock:** patch 951 still applies in `spi_nor_probe()` after the dirmaps and before `mtd_device_register()`, with `nor->id` and `nor->sfdp`; `spi-mt7621` still takes the clock of a message from `spi->max_speed_hz` and divides 193.3 MHz by a whole number. After flashing, `dmesg | grep spi-nor` shows `c84017 (SFDP CRC-32 8d73ddc9): up to 65000000 Hz, 131072 bytes read the same` on the test unit.
17. **GRO and threaded NAPI:** patch 601 still applies to `register_netdevice()` (`make target/linux/refresh`) and no driver of the image turns GRO on by itself (the QEMU bench checks `eth0`, the Wi-Fi access point and client and `wg0`; on the router, the commands of [Appendix C](#appendix-c-on-device-verification)); a device section with `gro '1'` still turns it on (bench). `eth0` still has `/sys/class/net/eth0/threaded` when the init script runs (`START=11`). If netifd gets an option for threaded NAPI, use it instead of `a5v4-threaded-napi`.
18. **Firmware updates from LuCI** (`luci-app-fwupdate`, [RESEARCH.md section 17](RESEARCH.md#17-firmware-updates-from-luci)):
    * `curl` with `ca-bundle` is still in the image and reaches GitHub: on the router, `curl -fsSL -o /dev/null https://github.com/Dreyk007/openwrt-ax3200/releases/latest/download/sha256sums` (a release asset, redirected over HTTPS to another host) succeeds, and the exit codes of [the script](package/a5v4/luci-app-fwupdate/root/usr/libexec/fwupdate) still mean what its list of codes for no connection says;
    * LuCI's Overview page still loads `view/status/include/*.js` and calls `load()` of each include on every refresh (`luci-mod-status`, `view/status/index.js`), and LuCI still puts the calls of one refresh into one JSON-RPC batch;
    * `ubus call system validate_firmware_image '{"path":"…"}'` and `sysupgrade -T` still check an image without writing it, and `sysupgrade` without `-n` still keeps `/etc/config` (`/etc/config/fwupdate` is no conffile of its own);
    * `MemAvailable` still leaves out up to half of the file cache (`si_mem_available()` in `mm/show_mem.c`), `/proc/sys/vm/drop_caches` is still writable, and the freed pages still reach `MemAvailable` within the 60 s the download waits (on the router: drop the cache and read `MemAvailable` every few seconds);
    * the bench check of the update check passes (a malta image is refused by `sysupgrade -T`, since malta has no `platform_check_image`).
19. **WAN link watch** (`a5v4-wan-watch`, [RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)):
    * `rt3050-esw` (`esw_rt3050.c`, `rt3050_esw_has_carrier()`) still sets `eth0`'s carrier from all ports ORed together, so `eth0.2` keeps carrier when the WAN port drops while any LAN port has link (drop `a5v4-wan-watch` once OpenWrt moves `mt76x8` to DSA, which gives each port its own netdev and carrier);
    * `swconfig dev switch0 port <p> get link` still prints `link:up` when the port has link, and `/etc/board.json` still lists the switch CPU port under `switch.<sw>.ports[@.device='<dev>'].num`;
    * the WAN is still configured as a switch VLAN (`eth0.<N>` matching a `switch_vlan`'s `vid` or `vlan` with untagged WAN port(s) and tagged CPU port);
    * `ifup` still restarts the DHCP client (`udhcpc`), `odhcp6c` and `pppd` on the WAN interfaces, and netifd's host dependency still tears down and brings back L2TP over a DHCP WAN when `wan` restarts (checked in the QEMU bench).
20. **watchcat:** `watchcat.init` still starts nothing without a `watchcat` section, and `luci-app-watchcat` still adds one (`addremove`); the files of `files/` still override a package's `/etc/config` file in the image.
21. **Patches shared with openwrt-ax3200** ([1.3](#13-patches-shared-with-openwrt-ax3200)): replace each one the new series carries in its upstream form, and compare the behaviour.

### 3.7. Build, flash, verify and publish

1. Build with `docker/run.sh ./build.sh`, check the kernel configuration ([2.5](#25-build-and-check-the-kernel-configuration)), run the QEMU bench and check the budget ([Appendix B](#appendix-b-flash-and-ram-budget-check)).
2. Flash. When moving between series, a clean flash (`sysupgrade -n`) is the safe default; keep a configuration backup (`sysupgrade -b`).
3. Run the full [Appendix C](#appendix-c-on-device-verification) checklist.
4. Update `README.md` and `README.ru.md` (versions, the branch name in `git clone -b …`, any changed facts) and this document.
5. Publish the new branch: `git push -u origin a5v4-26.xx`, make it the default branch on GitHub, and check that the OpenWrt CI workflows that came with the new release branch are disabled. Then run the release workflow ([BUILDING.md](BUILDING.md#github-actions)).

---

## Appendix A: Simulating a Merge Without Touching the Working Tree

`git merge-tree` performs a merge in memory and lists the conflicted files; the branch and the working tree are not modified.

```bash
# Real merge of an upstream ref into the current branch
git merge-tree --write-tree --name-only HEAD v25.12.7

# Proxy for a future update of a similar size: replay an older upstream range in reverse.
# Conflicts appear exactly where those upstream changes overlap with the fork's changes.
git merge-tree --write-tree --name-only --merge-base=v25.12.6 HEAD v25.12.5   # size of one point release
git merge-tree --write-tree --name-only --merge-base=v25.12.6 HEAD v25.12.0   # whole series so far
```

The first output line is a tree ID; with exit code 1 the following lines are the conflicted files.

## Appendix B: Flash and RAM Budget Check

On the build host, after a build:

```bash
K=build_dir/target-mipsel_24kc_musl/linux-ramips_mt76x8
ls -l bin/targets/ramips/mt76x8/*tplink_archer-c50-v4-squashfs-sysupgrade.bin   # image (limit 7616 KiB)
ls -l $K/root.squashfs                                                          # programs
ls -l $K/*archer-c50-v4*kernel*                                                 # kernel as written to flash
$(ls staging_dir/toolchain-mipsel_24kc_gcc-*_musl/bin/mipsel-openwrt-linux-size) $K/linux-*/vmlinux   # kernel RAM: text + data + bss
find build_dir/target-mipsel_24kc_musl/root-ramips/lib/modules -name '*.ko' | wc -l                  # loadable modules
```

Free space for settings = 7616 KiB − image size. The reference numbers are in [RESEARCH.md section 5](RESEARCH.md#5-compiler-and-flags).

On the router:

```bash
df -k /overlay                                         # free space for settings
dmesg | grep -m1 'Memory:'                             # kernel code, data and reserved RAM
awk '{s += $2} END {print s / 1024 " KiB"}' /proc/modules   # loaded modules
grep -E 'MemTotal|MemAvailable' /proc/meminfo          # 5 minutes after boot, and after an hour with clients
```

## Appendix C: On-Device Verification

```bash
# Version and kernel
grep DISTRIB_DESCRIPTION /etc/openwrt_release; cat /proc/version
ls /etc/uci-defaults/                          # must be empty: all first-boot scripts succeeded
ls /proc/sys/net/ipv6 > /dev/null && echo "IPv6 in the kernel (expected)"

# Kernel and modules
dmesg | grep -i 'unknown symbol'               # must print nothing (TRIM_UNUSED_KSYMS whitelist)
dmesg | grep -iE 'mt76|eeprom'                 # no fallback to default calibration data
lsmod                                          # the Wi-Fi stack (cfg80211, mac80211, mt76, crypto); wireguard, amneziawg only with a tunnel
grep -A2 'chacha20-mips' /proc/crypto | head -3   # with a tunnel up: WireGuard uses the MIPS assembler ChaCha20

# Firewall and routing
nft list tables                                # table inet fw4
nft list flowtables                            # flowtable ft with br-lan and the WAN device
uci get firewall.@defaults[0].flow_offloading  # 1
[ -e /proc/net/ip_mr_vif ] && echo "multicast routing in the kernel (not expected: no IPTV)"
for d in eth0 phy0-ap0 phy1-ap0; do ubus call network.device status "{\"name\":\"$d\"}" | grep '"gro"'; done   # false
cat /sys/class/net/eth0/threaded                # 1: threaded NAPI (/etc/init.d/a5v4-threaded-napi)
cat /sys/module/mt76x02_lib/parameters/delay_int /sys/module/mt7603e/parameters/delay_int   # 2419230730 (0x9032880a)
cat /sys/module/mt76x02_lib/parameters/tx_opt      # 15 (0xf): bits 0-3 (0328-0331); echo 0 > ... disables at runtime
# Persistent disable at boot (one options line in /etc/modules.conf carries both tx_opt and delay_int):
#   echo 'options mt76x02-lib tx_opt=0' >> /etc/modules.conf

# Firmware updates (luci-app-fwupdate)
cat /etc/a5v4_release                          # RELEASE (the tag of a release build), REPO, COMMIT
pgrep -f '^/bin/sh /usr/libexec/fwupdate-daemon'   # the checker, asleep between checks
/usr/libexec/fwupdate check; echo $?; cat /tmp/fwupdate/status.json   # 0: the latest release on GitHub

# WAN link watch (a5v4-wan-watch)
pgrep -af '^/bin/sh /usr/libexec/a5v4-wan-watch'   # watch switch0 0 wan wan6 15 (or idle without a switch WAN)
/usr/libexec/a5v4-wan-watch detect                 # switch0|0|wan wan6 on the default layout
swconfig dev switch0 port 0 get link               # port:0 link:up ...
logread -e a5v4-wan-watch                          # empty after a normal boot; logs restarts on link recovery

# Services
ps w | grep '[n]tpd'                           # ntpd with -l (NTP server)
iwinfo | grep -E 'ESSID|Channel|Encryption'
wg show
logread | grep -iE 'error|fail' | tail -20
```

While a connection runs through the router, `conntrack` entries with the `[OFFLOAD]` flag in `/proc/net/nf_conntrack` confirm that software flow offloading is active; check it for a wired client, a Wi-Fi client after `wifi reload`, the PPPoE WAN, WireGuard and the WISP client.

---

## Appendix D: Changes of openwrt-ax3200

[openwrt-ax3200](https://github.com/Dreyk007/openwrt-ax3200), the sibling build this one follows, often takes fixes first: cherry-picks of `openwrt-25.12`, fixes of packages both images carry (`uhttpd`, `libubox`, `wifi-scripts`, `https-dns-proxy`, `curl`), its own scripts and documents, and files of GitHub. Look at its commits at every update to a new OpenWrt release (sections 2 and 3), and before each release of this build.

```bash
git clone https://github.com/Dreyk007/openwrt-ax3200.git ../openwrt-ax3200   # once; later: git -C ../openwrt-ax3200 fetch
LAST=8661c087b1   # the last commit checked, from TODO.md ("Next releases")
git -C ../openwrt-ax3200 log --reverse --format='%h %ad %an | %s' --date=short $LAST..origin/xq-25.12
```

For each commit:
* **Not for this router:** MT7915, MT7622, the PPE and WED (HFO), UBI and the flash layout of the AX3200, the package manager and the restore of packages, `uclient-fetch` (not in this image).
* **A cherry-pick of `openwrt-25.12`** for a package of this image: check that the change is not here yet (`git -C ../openwrt-ax3200 show <commit> | git apply --check`), then take the upstream commit with its author: `git cherry-pick -x <hash in openwrt-25.12>` (its message names it). It joins the cherry-picks to drop with the next minor release ([TODO.md](TODO.md#next-releases)).
* **Its own fixes, features and documents:** what fits this router goes to the owner as a candidate, with its cost; the contents of the image change only with the owner's approval ([AGENTS.md](AGENTS.md#rules)).

Then write the last commit checked and the candidates into [TODO.md](TODO.md#next-releases).

**Checked up to `8661c087b1` (2026-11-23) on 2026-11-29**, from `c6e5cfe469` (2026-11-19), its `origin/xq-25.12`: the ppp, pppoe and flowtable kernel patches (`ce9b12a1f3`, `009e2f2b61`, `3498978777`), ppp 2.5.5 and its two fixes (`b30c1b59ae`, `10005f1b6e`, `d428012732`), the netifd backport (`932916d06d`), the two hostapd fixes (`9660680a22`, `f22129b8b0`), wifi-scripts (`9a2c126844`) and https-dns-proxy 2026.10.19 (`e310b7e738`) are taken (1.1); `luci-app-fwupdate` (`e664f5dd4e`) was compared and this build's curl version already has the deadline and the failure reason; `af12f20ac2`, `7fc1734950`, `930a17fe7e`, `14c18d7d56` and `5fe42f254c` are here already; `b1e00dec17` (luci-app-tuning), the mt76 commits for their chips and the documents are not for this router.
