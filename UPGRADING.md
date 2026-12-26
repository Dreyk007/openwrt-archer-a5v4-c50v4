# Upgrading to a New OpenWrt Release

This document describes how to move the `a5v4-25.12` branch of this repository to a new OpenWrt release:

* [Minor release](#2-minor-release-eg-25127--25128) — a new point release of the same series (e.g. 25.12.7 → 25.12.8). Done by **merging** the new upstream tag.
* [Major release](#3-major-release-eg-2512--26xx) — a new release series (e.g. 25.12 → 26.xx). Done by creating a **new branch** from the new upstream tag and **porting** (cherry-picking) the fork's commits.

Before an update, go through [1.2](#12-carried-until-upstream-has-it): the fork's copies to drop once upstream has the fix.

Unlike the AX3200 build this one does not use the official package repository or its kernel modules, so there is no vermagic to follow and no kernel configuration parity to keep. Instead, every update has to keep the kernel configuration of this build intact ([2.5](#25-build-and-check-the-kernel-configuration)), pass the QEMU bench and fit the flash and RAM budget ([Appendix B](#appendix-b-flash-and-ram-budget-check)).

**Contents:** [1. What the branch consists of](#1-what-the-branch-consists-of) · [2. Minor release](#2-minor-release-eg-25127--25128) · [3. Major release](#3-major-release-eg-2512--26xx) · [Appendix A](#appendix-a-simulating-a-merge-without-touching-the-working-tree) · [Appendix B](#appendix-b-flash-and-ram-budget-check) · [Appendix C](#appendix-c-on-device-verification) · [Appendix D](#appendix-d-changes-of-openwrt-ax3200)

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

`a5v4-25.12` = upstream release tag **`v25.12.7`** **+** the initial commit of the GitHub repository (merged once with `--allow-unrelated-histories`) **+** this build's commits.

```bash
BASE=v25.12.7                                                 # upstream tag the branch is based on
git log --oneline --no-merges $BASE..a5v4-25.12               # this build's commits
git log --oneline --first-parent $BASE..a5v4-25.12            # including the merges
```

### 1.1. This build's commits

Each row says what a file does, what to look for in a conflict and when to drop it. Why a default is what it is: [RESEARCH.md](RESEARCH.md). What waits upstream: [1.2](#12-carried-until-upstream-has-it). Plans are kept in the build's work list outside the repository; a change comes here with its files when it lands.

**New files** (cannot conflict with upstream):

| File | Purpose |
|---|---|
| `LICENSE` | GPL-2.0 text of the initial commit of the GitHub repository, so that GitHub shows the license (OpenWrt's own are `COPYING` and `LICENSES/`) |
| `build.sh` | The build: every feed restored to its commit, then `feeds-patches/<feed>/*.patch`; the seed (`--seed`, default `a5v4.config`) or its QEMU twin (`--qemu`, malta/le); the release flags of the programs ([RESEARCH.md section 5](RESEARCH.md#5-compiler-and-flags)); `--ccache`; `--dev`, the debug image ([AGENTS.md](AGENTS.md#building-and-testing)); the kernel fragment into `env/kernel-config`; a clean target build when the toolchain or the global flags change; `SOURCE_DATE_EPOCH`; `files/etc/a5v4_release` for the update check; `size-report.txt`. Stops the build on an option of the seed that did not apply after `make defconfig` (a renamed or removed package, a lost dependency), an unselected package of the image, a busybox link without its applet, a fragment line missing from the final kernel configuration and a module symbol missing from the whitelist. Depends on OpenWrt's make targets and the file names of `bin/targets/` |
| `a5v4-kernel.config` | Kernel fragment: the modules the image always loads built in, the approved options off ([RESEARCH.md section 3](RESEARCH.md#3-size-of-the-kernel)), `TRIM_UNUSED_KSYMS`. A new kernel can rename options: `build.sh` stops on a line missing from the final configuration ([2.5](#25-build-and-check-the-kernel-configuration)) |
| `a5v4-ksyms.txt` | Whitelist of `TRIM_UNUSED_KSYMS`: the union of `kernel-symbols.txt` of the router and of the QEMU build. Regenerate it after a change of the kernel or a module ([2.5](#25-build-and-check-the-kernel-configuration)) |
| `a5v4.config` | Seed of the build (`scripts/diffconfig.sh`): `reference.config` with the decisions of [RESEARCH.md section 10](RESEARCH.md#10-what-the-image-leaves-out). Re-validate it at every update ([2.4](#24-re-validate-the-seed-configuration)) |
| `reference.config` | The official configuration of 25.12.7 (`config.buildinfo` of ramips/mt76x8) reduced to `tplink_archer-c50-v4`: the reference for size comparisons. Replace it with the one of the new release (its content was the same in 25.12.6) |
| `files/etc/uci-defaults/99-a5v4-defaults` | First-boot defaults, once per configuration (markers in `/etc/config/a5v4`): flow offloading, `drop_invalid`, SSH on the LAN only, the WAN zone dropping, the NTP server and its DHCP option 42 (`a5v4.defaults.ntp_dhcp`); DoH (`a5v4.defaults.doh`) and the ACS presets (`a5v4.defaults.acs`) under markers of their own. On every flash: the release after the version in `/usr/lib/os-release`, and the group and other write permissions taken away from `/etc/dropbear` and `/etc/dropbear/authorized_keys` when the file exists, which dropbear 2026.95 refuses for root's key login (the earlier builds accepted such a file). Depends on the UCI options it sets ([3.6](#36-re-validate-every-assumption-of-this-build), item 13) |
| `files/etc/init.d/a5v4-threaded-napi` | Threaded NAPI on `eth0` at every boot (`START=11`); `a5v4.network.threaded_napi '0'` turns it off. An init script because the built-in driver creates `eth0` before procd starts ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). Drop it when netifd gets an option for threaded NAPI |
| `files/etc/init.d/a5v4-wan-watch`, `files/usr/libexec/a5v4-wan-watch` | Restarts the WAN interfaces when the WAN switch port gets its link back ([RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)); `a5v4.network.wan_watch '0'` turns it off; idle when `wan` is no switch VLAN. Depends on `swconfig` and `/etc/board.json` ([3.6](#36-re-validate-every-assumption-of-this-build), item 19). Drop it when `mt76x8` moves to DSA |
| `files/etc/config/watchcat` | An empty watchcat configuration in place of the package's rule (a reboot after 6 h without a reply from 8.8.8.8): nothing runs until a rule is added in LuCI ([RESEARCH.md section 10](RESEARCH.md#10-what-the-image-leaves-out)). Compare it with the package's `watchcat.config` at every update |
| `target/linux/generic/hack-6.12/601-net-leave-GRO-off-on-new-network-devices.patch` | Every new network device starts without GRO; netifd's `gro '1'` or `ethtool` turns it on ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). Refresh it when `register_netdevice()` changes. A choice of this build, not for upstream |
| `target/linux/ramips/patches-6.12/950-*.patch` | `spi-mt7621`: the test clocks `test_speed_hz` and `test_read_speed_hz` (0, the default, changes nothing), to try a faster flash clock with `tests/router/spitest.sh`. Refresh it when the driver changes |
| `target/linux/ramips/patches-6.12/951-*.patch` | spi-nor: `openwrt,fast-frequencies` of the flash node; the chip keeps the first clock at which a read check at boot passes, `dmesg` logs the chip and its clock. Depends on `spi_nor_probe()` ([3.6](#36-re-validate-every-assumption-of-this-build), item 16); not for upstream as it is |
| `target/linux/ramips/patches-6.12/978-*.patch` | net/skbuff: `pskb_expand_head()` warns and fails instead of `BUG()` on bad arguments (net-next `c7d8bc3dd511`). Drop it on a kernel that has the commit (1.2) |
| `target/linux/ramips/patches-6.12/983-*.patch` | pppoe: hash the session address a word at a time (Linux mainline `ff393252f99f`), from openwrt-ax3200 `ce9b12a1f3`. Drop it on a kernel that has its commit (1.2) |
| `target/linux/ramips/patches-6.12/984-*.patch` | `generic/pending-6.12/650` (PPPoE GRO) brought to the version of Linux v7.2 (`55a5d8fca836`), from openwrt-ax3200 `009e2f2b61`. Drop it with `650` on a kernel that has the commit |
| `target/linux/ramips/patches-6.12/985-*.patch` … `987-*.patch` | Flowtable fixes of Linux mainline, from openwrt-ax3200 `3498978777`: MAXACK cleared when a TCP flow leaves the fast path, the CLOSING state, the checksum after a popped VLAN or PPPoE header. `986` follows the timeout rework of 6.12.113 (`nf_ct_refresh(ct, timeout)`) and keeps `NF_FLOW_CLOSING` at the end of `nf_flow_flags`. Drop each on a kernel that has its commit (1.2) |
| `package/kernel/mt76/patches/0300-*.patch` … `0322-*.patch` | `0300`–`0321`: fixes of `openwrt/mt76` master for mt7603, mt76x02/mt76x2 and the common code, each with `cherry picked from commit …`; `0322`: the own fix of the mt7603 dynamic sensitivity ([RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master)). OpenWrt's own `0300` patch of 25.12.7 (mt7915) sits next to our `0300`; our series still applies at fuzz 0 on `39c960c3` (2.2). Drop each one the mt76 of a release contains ([2.2](#22-merge-the-new-tag)) |
| `package/kernel/mt76/patches/0324-*.patch` … `0327-*.patch` | `0324` (EDCA after a slot time change) and `0325` (RSSI from RCPI): open pull requests of `openwrt/mt76`, named in the patches. `0326`, `0327` own: the parameter `delay_int` of `mt76x02_lib` and `mt7603e`, delay interrupts of the WPDMA, on by default ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). Drop `0324` and `0325` when mt76 has them; `0326` and `0327` need `param_ops_uint` in `a5v4-ksyms.txt` |
| `package/kernel/mt76/patches/0328-*.patch` … `0331-*.patch` | Own: fewer register reads in the 5 GHz TX path of `mt76x02`, one bit each of the parameter `tx_opt` (`0xf` by default, `0` turns all off; [RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). `0329` also touches the common `dma.c`. Drop each when mt76 has it (1.2) |
| `package/kernel/mt76/patches/0334-*.patch` | Own: `mt76_sw_scan()` clears the survey of the operating channel, so that ACS compares the channels fairly ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)). Drop it when mt76 has it (1.2) |
| `package/kernel/mt76/patches/0335-*.patch` … `0345-*.patch` | 11 fixes of `openwrt/mt76` master after `0936617`: replay and PN checks, the group wcid of mt76x02, PSE resets of mt7603, the QoS control read, and the upstream versions of the dropped own `0323` and `0333`. `[adapted: …]` marks the patches with 25.12 context. Drop each one the mt76 of a release contains |
| `package/kernel/mt76/patches/0346-*.patch` … `0355-*.patch` | Ten fixes of `openwrt/mt76` master after `10be1829` (`0346`–`0350`) and of Felix Fietkau's `pending` branch (`0351`–`0355`, which he rebases): the MT7603 dead-broadcast recovery, a NULL check in `mt76_tx()`, two out-of-bounds reads in mt7603, an MTD reference leak, the RX PN state of a pairwise key, the group PN check of the mt76x02 station interface, and stale TX status fields ([RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master)). `[adapted: …]` marks `0348` and `0354` with 25.12 context. Drop each one the mt76 of a release contains; the pending ones by their subject ([1.2](#12-carried-until-upstream-has-it)) |
| `package/network/services/hostapd/patches/471-*.patch` | One log line per missing survey field per ACS run instead of one per survey call (both radios report no noise floor). Extends OpenWrt's `470-survey_data_fallback.patch`: check it against `470` on hostapd updates |
| `package/network/services/hostapd/patches/472-*.patch` | `acs_scan_duration` (ms, `0` changes nothing): the dwell of the ACS scans, passed to mac80211 as an advisory measurement duration ([RESEARCH.md section 19](RESEARCH.md#19-automatic-channel-selection)). Check `driver.h`, `driver_nl80211_scan.c` and `wpa_supplicant/scan.c` on hostapd updates |
| `package/network/services/hostapd/patches/923-*.patch` | A late TX status of a Deauth or Disassoc frame no longer runs its callback again. OpenWrt main `e8e130a85f50`, from openwrt-ax3200 `f22129b8b0`; `PKG_RELEASE` 12. Drop it when the hostapd of the build has it (1.2) |
| `package/network/config/netifd/patches/0001-*.patch` … `0006-*.patch` | Six netifd commits of 2026-10 of OpenWrt main, from openwrt-ax3200 `932916d06d`: netifd stops its helpers on exit, so pppd ends the PPPoE session and the DHCP clients release their leases before a sysupgrade. `PKG_RELEASE` 3. Drop them with the netifd that has them (1.2) |
| `package/a5v4/luci-app-fwupdate/` | Firmware updates from LuCI ([RESEARCH.md section 17](RESEARCH.md#17-firmware-updates-from-luci)): the updater module shared with openwrt-ax3200, the same code in both builds, set up only through `CONFIG_FWUPDATE_*` of `a5v4.config` (`ID`, `NAME`, `MENU`, `PROTECTED`, `PACKAGES`, `SUPPORT_URL`, `SELF_UPDATE`, `CACHE`, `MEMCHECK`, `ROLLBACK_MIN`, `PUBKEYS`); its `README.md` describes the options, the core (launchers, daemon, off switch, self-update, rpcd plugin), the signed updater package, `defaults.uc`, the keys and API level 1. The page is *Archer A5 / C50 v4 → Build updates* (`admin/a5v4/fwupdate`, alias `admin/system/fwupdate`); rollback down to `v25.12.7-a5v4-r1`, the memory test with `MemAvailable` + 6 MiB, comment lines emptied in the installed ucode. An open update page opens itself again, once per package, when another updater package becomes active, unless a dialog is open, something runs or the user has unsaved changes on it. Depends on LuCI's Overview includes, `validate_firmware_image`, `sysupgrade -T` and `usign` (`+FWUPDATE_SELF_UPDATE:usign`); checks: [3.6](#36-re-validate-every-assumption-of-this-build) item 18; how to take a newer version: [2.8](#28-update-the-documentation-and-publish) |
| `package/utils/a5v4-diag/Makefile` | The tools of the debug image: `kprof` and `udpblast` from `tests/router`, the scripts of `tests/router` in `/usr/share/a5v4-diag`. Only `build.sh --dev` selects it |
| `feeds-patches/luci/0001-*.patch` | On top of the *Exclude DFS channels* flag (`acs_exclude_dfs`) that the 25.12.7 LuCI pin carries (`0ffd555907`): *Include channels 12 and 13 in automatic channel selection* on 2.4 GHz, `retain` on both fields so that other saves keep the presets of `77_wireless`, the Russian strings. The Russian label and description of the upstream flag are filled in where the new `ru/base.po` already has their entries (a second copy is a duplicate for `msgfmt -c`). Check `CBIWifiFrequencyValue` and the `.po` context on LuCI feed updates |
| `feeds-patches/packages/0001-*.patch` | `https-dns-proxy`: the backup of an empty dnsmasq server list is no longer taken for a missing one ([RESEARCH.md section 14](RESEARCH.md#14-encrypted-dns-doh)). Drop it with the package version that has the fix (1.2) |
| `feeds-patches/packages/0002-*.patch` | `xl2tpd` built with `-std=gnu17` for GCC 15. Drop it once xl2tpd builds with GCC 15 as it is (1.2) |
| `feeds-patches/packages/0003-*.patch` | `xl2tpd` not started at boot: `/lib/netifd/proto/l2tp.sh` starts it on demand (an LNS needs `/etc/init.d/xl2tpd start` in `/etc/rc.local`). Keep it while `l2tp.sh` starts xl2tpd itself ([3.6](#36-re-validate-every-assumption-of-this-build), item 5) |
| `feeds-patches/packages/0004-*.patch` | https-dns-proxy 2026.10.19: the proxies no longer exit every few seconds while the WAN is down. Applies after `0001`; from openwrt-ax3200 `e310b7e738`. Drop it with the package version that has it (1.2) |
| `feeds-patches/packages/0005-*.patch` | https-dns-proxy keeps the DoH servers of dnsmasq across a reboot (an enabled service's `shutdown()` leaves dnsmasq alone), with tests of the package; from openwrt-ax3200 `bd44a64db8`. Drop it with the package version that has it (1.2) |
| `docker/Dockerfile`, `docker/run.sh` | Build container (Debian testing) with the prerequisites of the build and the tools of the QEMU bench; `run.sh` runs a command with the checkout at `/work`, as the owner of the checkout or, with `--bench`, as root with network rights |
| `tests/qemu/bench.sh` | QEMU bench of the `--qemu` image: a LAN client and an ISP side (DHCP, DNS, PPPoE, L2TP, WireGuard, an internet host) in network namespaces, the WAN card in PCI slot `0x14` with its own IRQ ([RESEARCH.md](RESEARCH.md#method-and-sources)), the serial console and the QEMU monitor on sockets. A new feature gets its check here ([AGENTS.md](AGENTS.md#building-and-testing)) |
| `tests/router/` | Measurements on the router and their host side, not in the release image: A/B of images and profiles (`router-bench.sh`, `luci-bench.sh`), the profiler `kprof.c` and the load `udpblast.c`, the test loops with clients at the site (`labtest.sh`, `wifitest.sh`, `irqlab.sh`, `autolab.sh` and their clients), hang, flash and ACS tests (`hangload.sh`, `hangtcp.sh`, `spitest.sh`, `acstest.sh`) and their summaries (`irqsum.py`, `acssum.py`, `modsym.py`, `modlines.py`). They depend on the log lines, debugfs files and LuCI calls they read: run them against the image they were written for |
| `tests/mt76-debug/` | The debug series of the 5 GHz TX research (`0328`–`0331` with debugfs switches, `0332`, the counters `0399`). Not applied by the build ([AGENTS.md](AGENTS.md#building-and-testing)) |
| `.github/workflows/build-a5v4.yml`, `.github/workflows/fwupdate-sign-test.yml`, `.github/scripts/fwupdate-release-json.py`, `.github/scripts/fwupdate-updater.py`, `.github/scripts/fwupdate-package.sh` | The release workflow (`workflow_dispatch`) and the shared updater scripts of openwrt-ax3200: the build, the signed `fwupdate-<tag>.tar.gz` (`FWUPDATE_SIGN_KEY`, `CONFIG_FWUPDATE_PUBKEYS`; without them a warning and the release goes out without it), `release.json` with `--id a5v4`, `--min-target` from the `rollback_min` input and `--updater`, `sha256sums` and attestation ([BUILDING.md](BUILDING.md#github-actions)); `fwupdate-sign-test.yml` tests the signing for a tag. Depends on the file names of `bin/targets/ramips/mt76x8/`, `package/*/luci-app-fwupdate` and the usign commit in `package/system/usign/Makefile` |
| `README.ru.md`, `BUILDING.md`, `BUILDING.ru.md`, `UPGRADING.md`, `RESEARCH.md`, `FORKING.md`, `FORKING.ru.md` | Documentation; `FORKING*.md` tell a fork what follows it by itself, the secret and keys it needs and what it changes by hand |
| `AGENTS.md`, `CLAUDE.md` | Guidance for coding agents; `CLAUDE.md` only imports `AGENTS.md` for Claude Code |

**Edits of upstream files** (possible conflict points):

| File | Change |
|---|---|
| `README.md` | Replaced by the README of this build (English, with `README.ru.md`). Keep ours |
| `.gitignore` | `/files` removed (the build's `files/` is tracked), `/files/etc/a5v4_release` added (`build.sh` writes it) |
| `.github/ISSUE_TEMPLATE/bug-report.yml`, `config.yml` | Replaced by a short form for this build, after openwrt-ax3200. Keep ours |
| `.github/FUNDING.yml` | Lists the build's support page (`custom: [ 'https://dreyk007.github.io/support/' ]`), so GitHub shows the Sponsor button. Keep ours |
| `target/linux/ramips/dts/mt7628an_tplink_archer-c50-v4.dts` | The SPI flash at 48.3 MHz instead of the 10 MHz of `mt7628an_tplink_8m*.dtsi`, 64.4 MHz for a chip that passes the read check of patch 951 ([RESEARCH.md section 12](RESEARCH.md#12-tests-on-the-router)). Conflicts when upstream edits the flash node |
| `target/linux/ramips/files/drivers/net/ethernet/ralink/esw_rt3050.c` | The WAN port, which `mediatek,portmap` leaves out of the LAN, stays disabled until userspace configures the switch (`wan_isolated`, `esw_apply_user_config()`). Conflicts in `esw_hw_init()`, `esw_set_port_bool()` and the ops of the driver. Drop it when the driver of a release isolates the WAN port itself (1.2) |
| `target/linux/ramips/files/drivers/net/ethernet/ralink/mtk_eth_soc.c`, `mtk_eth_soc.h`, `ethtool.c` | `ethtool -C` sets the delay interrupt of the frame engine; 200 µs or 16 frames received and 200 µs or 32 sent by default ([RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)). Conflicts in `fe_handle_irq()`, `fe_poll()`, `fe_hw_init()`, `fe_open()` and `fe_stop()`. Drop it when upstream has it (1.2) or the target moves to the mainline `mtk_eth_soc` |
| `toolchain/gcc/Config.version`, `toolchain/gcc/common.mk`, `toolchain/gcc/patches-1[345].x/` | GCC 15.3.0 by three commits of OpenWrt main (`d8458334a7`, `59c07e6053`, `97424f9c86`) and two ext-dce fixes of main (`da1e6d9daf`: `004`, `15863887fd`: `001`), all with `-x`; the seed selects GCC 15. Drop the five on a series whose default GCC has the fixes (1.2) |
| `package/kernel/mt76/Makefile` | `PKG_RELEASE` above upstream's (6 against 4 in 25.12.7), so that the packages with the `03xx` patches differ from the official ones. In a conflict take upstream's version and set the release above both sides |
| `package/kernel/mac80211/Makefile`, `package/base-files/Makefile`, `package/base-files/files/etc/uci-defaults/77_wireless` | Wi-Fi defaults at build time (`PACKAGE_MAC80211_*`, from openwrt-ax3200 `5b3ea79096`, `75f48c71a9`): both radios on, the country, SSID and password of the seed; per band the channel, width and ACS presets; WPA2 on 2.4 GHz, `sae-mixed` on 5 GHz where `hostapd -vsae` reports SAE. `77_wireless` runs `wifi config` itself, since the hotplug event that does it can come later (from openwrt-ax3200 `14950aab80`), sets up only the untouched network it creates (from Deci8BelioS/openwrt-ax3200 `4fdbd72156`), and nothing when the settings were kept (from openwrt-ax3200 `e8c9a0260a`): it exits while `/sysupgrade.tgz` is there, which `/etc/init.d/done` deletes after the `uci-defaults` have run. Conflicts in the config block of `kmod-mac80211` and in `PKG_CONFIG_DEPENDS` of base-files; port them again on a new series (1.2) |
| `feeds.conf.default` | The `amneziawg` feed ([awg-openwrt](https://github.com/Slava-Shchipunov/awg-openwrt)) pinned to a commit ([RESEARCH.md section 13](RESEARCH.md#13-vpn-wireguard-and-amneziawg)). Keep the line in a conflict; a new kernel may need a newer commit |
| `package/kernel/linux/modules/netsupport.mk` | `kmod-wireguard`, `kmod-l2tp` and `kmod-pppol2tp` without `AUTOLOAD`: they load when a tunnel needs them. Conflicts when upstream edits these `KernelPackage` blocks |
| `package/network/services/ppp/` | ppp 2.5.5 of OpenWrt main without its ujail, from openwrt-ax3200 `b30c1b59ae`; `files/ppp.sh` quotes `reqprefix` and `ip6table` (`10005f1b6e`), `files/lib/netifd/ppp6-up` adds no `<iface>_6` next to a DHCPv6 interface (`d428012732`). `PKG_RELEASE` 6. Conflicts when upstream changes ppp (1.2) |
| `package/network/config/wifi-scripts/files-ucode/usr/share/ucode/wifi/hostapd.uc` | `acs_exclude_dfs` dropped at 160 and 320 MHz, from openwrt-ax3200 `9a2c126844`; nothing changes here at 80 MHz. `PKG_RELEASE` 3, one above upstream's. Conflicts in `generate()` (1.2) |

### 1.2. Carried until upstream has it

The changes of this fork that were sent upstream, that upstream fixed in its own way, or that wait for a newer kernel, package or series. Rows marked *(AX3200)* come from openwrt-ax3200, which follows their upstream state; this build submits its own rows itself. Check this table on every update, minor or major. When one is upstream, replace the fork's copy with the upstream version:
* take the newer package, feed or kernel revision that has it, or cherry-pick the upstream commit;
* drop the fork's patch;
* adapt what depends on it: `77_wireless`, `99-a5v4-defaults`, the bench, README.

The upstream version can behave differently, so compare the behaviour, not only whether it applies: openwrt/luci#9295 went in as *Exclude DFS channels*, the inverse of the checkbox this build first carried. Cherry-picks of `openwrt-25.12` are not listed: they leave with the next minor release (2.2). Status as of 2026-12-23; update a row when its status changes.

| Here | Upstream | Replace or drop when |
|---|---|---|
| mt76 `0322` (mt7603 dynamic sensitivity from 0) | [openwrt/mt76#1198](https://github.com/openwrt/mt76/pull/1198), opened 2026-11-28; v2 on 2026-12-07 with the bounds of Chen Minqiang's version | mt76 `PKG_SOURCE_VERSION` contains it ([2.2](#22-merge-the-new-tag)) |
| mt76 `0328`–`0331` (5 GHz TX path, `tx_opt`) | `0328` as [openwrt/mt76#1193](https://github.com/openwrt/mt76/pull/1193), `0329`–`0331` as [openwrt/mt76#1194](https://github.com/openwrt/mt76/pull/1194), both opened 2026-11-26; #1194 v2 on 2026-12-07 (`0330` by the packet ID alone) | mt76 contains each; the `tx_opt` bits of the others stay |
| mt76 `0334` (fresh survey at a scan), also in openwrt-ax3200 | [openwrt/mt76#1191](https://github.com/openwrt/mt76/pull/1191), opened 2026-11-23 | mt76 contains it |
| mt76 `0324`, `0325` | Pull requests of others: [openwrt/mt76#941](https://github.com/openwrt/mt76/pull/941) (EDCA, no activity since 2025-03-19), [openwrt/mt76#1136](https://github.com/openwrt/mt76/pull/1136) (RSSI from RCPI, our review of 2026-11-23) | mt76 contains each |
| mt76 `0300`–`0321`, `0335`–`0345` | In `openwrt/mt76` master (`10be1829`, 2026-11-27); 25.12 pins `39c960c3` (also in 25.12.7) | The mt76 of 25.12 is updated past them; drop each one it contains ([2.2](#22-merge-the-new-tag)) |
| mt76 `0346`–`0350` | In `openwrt/mt76` master (`ddead0a7`, 2026-12-06); 25.12 pins `39c960c3` (also in 25.12.7) | The mt76 of a release contains them; drop each one it contains |
| mt76 `0351`–`0355` | `pending` at `e64dbfa6` (2026-12-08); Felix Fietkau rebases the branch, so the hashes change there | The mt76 of a release contains their subjects; drop by subject, not by hash |
| `mtk_eth_soc.c`, `ethtool.c` (delay interrupt by `ethtool -C`) | [openwrt/openwrt#26995](https://github.com/openwrt/openwrt/pull/26995), opened 2026-11-28 from the branch `pr/ralink-eth-delay-int` of `Dreyk007/openwrt-ax3200`; since 2026-11-29 off by default on every SoC, on for a board by `mediatek,*-delay-*` properties of its Ethernet node, set for the Archer C50 v4 in a second commit | 25.12 has it, or the target moves to the mainline `mtk_eth_soc`. If the second commit is dropped upstream, set the properties in the device tree of this build to keep the delay on |
| `esw_rt3050.c` (WAN port disabled until configured) | Not submitted: commented in openwrt/openwrt#25123 on 2026-11-23; the DSA driver of the MT7628 switch removes the leak | The switch driver of a release keeps the WAN port isolated until it is configured |
| `feeds-patches/packages/0001` (https-dns-proxy backup), also in openwrt-ax3200 | [openwrt/packages#31416](https://github.com/openwrt/packages/pull/31416), closed on 2026-11-26 in favour of the same fix in [mossdef-org/https-dns-proxy#13](https://github.com/mossdef-org/https-dns-proxy/pull/13), merged on 2026-12-10 | The package version has either |
| `feeds-patches/packages/0002` (xl2tpd as C17), also in openwrt-ax3200 | Fixed another way: xl2tpd 1.3.20 ([openwrt/packages#31377](https://github.com/openwrt/packages/pull/31377)), master since 2026-11-21, not in `openwrt-25.12` | The feed has 1.3.19 or newer, or xl2tpd builds with GCC 15 as it is; check L2TP on the bench |
| `feeds-patches/packages/0003` (xl2tpd not at boot), hostapd `471`, `472` | Not submitted (`471` has nothing to apply to in main, which dropped `470`) | Kept; on a new series check `470` first ([3.6](#36-re-validate-every-assumption-of-this-build)) |
| `feeds-patches/packages/0004` (https-dns-proxy 2026.10.19) *(AX3200)* | The fix is `63c49b4` of the daemon's upstream (aarond10). [mossdef-org/https_dns_proxy#1](https://github.com/mossdef-org/https_dns_proxy/pull/1), the merge into the branch the package builds, was closed on 2026-12-03: the package is to build aarond10's repository again, and its update to 2026.10.19 waits for the maintainer | The feed has 2026.10.19 or newer; check the WAN outage on the bench |
| `feeds-patches/packages/0005` (https-dns-proxy, reboot) *(AX3200)* | [mossdef-org/https-dns-proxy#16](https://github.com/mossdef-org/https-dns-proxy/pull/16), merged on 2026-12-09 (`1793616ba9`) | The packages feed has it |
| `978` (`pskb_expand_head()` without `BUG()`) *(AX3200)* | Neither build: net-next `c7d8bc3dd511`, not marked for stable | A kernel that has it (`make target/linux/refresh` reports the patch as applied) |
| `983`–`987` (pppoe, flowtable) *(AX3200)* | Linux mainline `ff393252f99f`, `55a5d8fca836`, `d9d7b489416d`, `fdbaf5163331`, `baa3c65435fb`; none in stable 6.12.122 | Each on a kernel that has its commit; `984` together with `650` on `55a5d8fca836` |
| netifd `patches/000[1-6]` *(AX3200)* | [openwrt/netifd#116](https://github.com/openwrt/netifd/pull/116), cherry-picks for netifd's `openwrt-25.12` branch; the `[25.12]` package update follows | The release's netifd (`PKG_SOURCE_VERSION`) contains `1595cd7b25` … `2922ee8232`; check a PPPoE sysupgrade on the bench |
| ppp 2.5.5, `ppp.sh`, `ppp6-up` *(AX3200)* | 2.5.5 is in OpenWrt main; `ppp6-up`: [openwrt/openwrt#26998](https://github.com/openwrt/openwrt/pull/26998) (main), there as a check in `ppp.sh`; the `[25.12]` cherry-pick follows the merge | 25.12 has ppp 2.5.5 and #26998 |
| hostapd `923` *(AX3200)* | Neither build: OpenWrt main `e8e130a85f50` (Felix Fietkau), not in `openwrt-25.12` | The hostapd of the build has it |
| `hostapd.uc` (`acs_exclude_dfs` at 160 MHz) *(AX3200)* | [openwrt/openwrt#26996](https://github.com/openwrt/openwrt/pull/26996) (main), reworked on 2026-11-29 (`1dc32501e0`) to check the radio's channel flags; the `[25.12]` cherry-pick follows the merge | `openwrt-25.12` carries it; the radios here stay at 80 MHz |
| GCC 15.3.0 and the ext-dce fixes (the first three commits also in openwrt-ax3200) | Neither build: OpenWrt main, not in `openwrt-25.12` | A series whose default GCC has the ext-dce fixes (15.3.0 with `001` and `004`, or 15.4.0), with the GCC options of the seed ([3.6](#36-re-validate-every-assumption-of-this-build), item 2) |
| Wi-Fi defaults at build time (`PACKAGE_MAC80211_*`, `77_wireless`) *(AX3200)* | Not submitted: a feature of the tree openwrt-ax3200 is based on | Port it again on a new series; if OpenWrt gains build-time Wi-Fi defaults, move the seed to them |

None of the changes openwrt-ax3200 submitted for its own hardware (the PPE accounting, bridger, uclient, DDNS) is in this build.

---

## 2. Minor Release (e.g. 25.12.7 → 25.12.8)

Expected effort: **few conflicts**, at the edits of upstream files in 1.1 and at the cherry-picks of the previous release (a release brings them again in its own form; 1.1 stops listing them after the merge). The 25.12.6 → 25.12.7 merge had ten conflicted files, all of that kind: `PKG_RELEASE` in the Makefiles of mt76, hostapd, ppp, dnsmasq and busybox (both sides had raised it); patches `100` and `200` of dnsmasq and `014` and `015` of busybox (the fork's adapted copies against the tag's); the ca-certificates Makefile with the `0002-blacklist-certs.patch` that goes (the CA left the Mozilla bundle). A simulation on 2026-10-31, when the branch held only the documentation, merged `upstream/openwrt-25.12` without conflicts.

Below, `NEW=25.12.8` and `OLD=25.12.7`.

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

Merge release tags, not the branch head: a tag is what OpenWrt built and tested as a whole. The build does not depend on the official kmods, so a fix of `openwrt-25.12` that should not wait for the next release can be taken with `git cherry-pick -x` in between; its row in 1.1 says that the release brings it again.

If a conflict happens anyway:

* `README.md` — keep ours (`git checkout --ours README.md`); upstream only has the generic OpenWrt README.
* `.github/FUNDING.yml` — keep ours: it lists the build's support page.
* Makefiles / scripts — keep both changes: take upstream's version and re-apply the fork's lines (see [1.1](#11-this-builds-commits)).
* `package/kernel/mt76/Makefile` — take upstream's version and set `PKG_RELEASE` above both sides, so the packages with our `03xx` patches differ from the official ones. The same holds for hostapd, ppp and wifi-scripts (ppp keeps our `PKG_VERSION`).
* Files whose fork copy was a cherry-pick the release brings again (Makefiles of dnsmasq and busybox, their patches, ca-certificates) — take upstream's version; a patch the tag no longer carries is removed with it (`git rm`).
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

A `^commit` pin that moves does not move an existing clone: `scripts/feeds update -a` skips a feed that is already cloned when its pin in `feeds.conf.default` differs. Remove the old clones (`rm -rf feeds/<name>`) before the update, then check that every feed is at its pin (`git -C feeds/<name> rev-parse HEAD` against `feeds.conf.default`). `build.sh` relies on these pins: it restores every feed to its commit and applies `feeds-patches/<feed>/*.patch`, stopping on a patch that does not apply.

Then go through [1.2](#12-carried-until-upstream-has-it) and the feed patches of the build (`feeds-patches/`): a new feed revision may carry one of them in its upstream form, or change the file a patch touches (in 25.12.7 the new `ru/base.po` already had the entries `feeds-patches/luci/0002` added; the patch applied but `msgfmt -c` reported duplicates, so it was rebuilt on the new pin).

### 2.4. Re-validate the seed configuration

```bash
cp a5v4.config .config && make defconfig
./scripts/diffconfig.sh > /tmp/a5v4.config.new
diff a5v4.config /tmp/a5v4.config.new
```

No output means nothing changed. Otherwise review the difference (renamed/removed packages or options, a package the image left out coming back as a dependency), then `cp /tmp/a5v4.config.new a5v4.config`. Never edit the seed by hand. `build.sh` stops at options that did not apply, but it does not show new ones.

### 2.5. Build and check the kernel configuration

```bash
docker/run.sh ./build.sh --ccache       # in the build container; ./build.sh alone on a prepared host
```

A kernel version bump can rename or drop options of the kernel fragment, and OpenWrt's own options win over it. `build.sh` stops when a line of the fragment is not in the final configuration (the QEMU build only warns: malta lacks the LEDs and the USB PHY of the router). New options without a value stop the kernel build (`syncconfig`); list them all at once with `make ARCH=mips listnewconfig` in the kernel tree and set them in the fragment. Then:

```bash
C=$(ls build_dir/target-mipsel_24kc_musl/linux-ramips_mt76x8/linux-*/.config)
grep -E '^(# )?CONFIG_(IPV6|NF_TABLES_INET|IP_MROUTE|IPV6_MROUTE)[= ]' "$C"   # IPv6 and inet tables on, multicast routing off (no IPTV)
```

A new kernel can also change the interface a backported patch uses: in 6.12.113 `nf_ct_refresh()` lost its `skb` argument, and the 25.12.7 merge rebased `986` on it. Run `make target/linux/clean target/linux/prepare V=s` first and read its log: a patch that applies with fuzz or an offset still prepares, but refresh its hunk headers until the log is clean. If a kernel patch no longer applies after a kernel version bump, refresh it with `make target/linux/refresh` and review the result. If the image grew past `IMAGE_SIZE` (7616 KiB), the build fails in `check-size`. `build.sh` also stops when a module of the image needs a symbol that `TRIM_UNUSED_KSYMS` dropped. Regenerate the whitelist from both builds (each writes the symbols its modules need, even when the check fails) and build again:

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

All checks must pass. Then compare the sizes with the previous release ([Appendix B](#appendix-b-flash-and-ram-budget-check)) and explain any growth in the merge commit or the release notes.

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
grep -rn "$OLD" README.md README.ru.md UPGRADING.md RESEARCH.md   # version numbers, kernel version
# edit, then:
git add -A && git commit -m "docs: update to OpenWrt $NEW"
git push origin a5v4-25.12
git tag -d backup/pre-v$NEW
```

Then build and publish the release with the workflow (*Actions → Build Archer A5 v4 / C50 v4 firmware → Run workflow*, [BUILDING.md](BUILDING.md#github-actions)); the tag is `v$NEW-a5v4-r1`. Leave the workflow input `rollback_min` and `CONFIG_FWUPDATE_ROLLBACK_MIN` at `v25.12.7-a5v4-r1`: the oldest release offered for rollback stays the first release with this updater, also across later OpenWrt versions, so that a 25.12.8 router can still go back to 25.12.7. It rises only when an older release must no longer be offered (when it cannot take the settings back, for example), and the owner decides that.

**The updater module** (`package/a5v4/luci-app-fwupdate`) and the three shared scripts in `.github/scripts/` are shared with openwrt-ax3200; this build sets the module up only through `CONFIG_FWUPDATE_*` in `a5v4.config` and the module names no device. To take a newer version of the module from openwrt-ax3200: replace `package/a5v4/luci-app-fwupdate` with their `package/ax3200/luci-app-fwupdate` and `.github/scripts/fwupdate-{release-json,updater}.py`, `fwupdate-package.sh` with theirs; compare the `CONFIG_FWUPDATE_*` lines of their `ax3200.config` with `a5v4.config` (a new option needs its line here: `ID="a5v4"`, `NAME="Archer A5 v4 / C50 v4"`, `MENU="Archer A5 / C50 v4"`, `PACKAGES` off, `MEMCHECK` and `SELF_UPDATE`/`CACHE` on, `ROLLBACK_MIN` stays `v25.12.7-a5v4-r1` unless the owner raises it, `PUBKEYS` empty until the keys exist); build and check the generated `build.json`, the installed `menu.d/luci-app-fwupdate.json` and `ucode/fwupdate/defaults.uc`; run the firmware section of the bench. Differences openwrt-ax3200 needs go back there as patches with its `package/ax3200/...` paths ([3.6](#36-re-validate-every-assumption-of-this-build), item 18).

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
OLDBASE=v25.12.7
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
| `.github/FUNDING.yml` | Keep ours: it lists the build's support page. |
| `package/kernel/mt76/Makefile` | Upstream's version, `PKG_RELEASE` one higher. |
| `toolchain/gcc/…` | Drop the GCC backport if the new series has the version; otherwise port it again. |
| `package/kernel/linux/modules/netsupport.mk`, `feeds.conf.default` | Drop the `AUTOLOAD` of `kmod-wireguard` again; keep the `amneziawg` feed line (a newer commit for a new kernel). |
| `package/kernel/mac80211/Makefile`, `package/base-files/Makefile`, `77_wireless` | Re-apply the Wi-Fi defaults. |
| `.gitignore` | Remove the `/files` line again, and add `/files/etc/a5v4_release`. |

During a cherry-pick: resolve, `git add <files>`, `git cherry-pick --continue`.

### 3.6. Re-validate every assumption of this build

A new series can change any of the underlying facts. Check each item before building:

1. **Device support:**
    * `tplink_archer-c50-v4` still exists in `target/linux/ramips/image/mt76x8.mk` with `IMAGE_SIZE := 7616k`, the same `TPLINK_*` values and `IMAGES := sysupgrade.bin`;
    * the partitions of `mt7628an_tplink_8m-split-uboot.dtsi` are unchanged;
    * OpenWrt lists 8/64 devices as not recommended: check the release notes that the series still builds images for them.
2. **Toolchain:** the default GCC version of the series. If it is 15.3.0 or newer, drop `CONFIG_TOOLCHAINOPTS` / `CONFIG_GCC_USE_VERSION_*` from the seed and the backport, except the two ext-dce fixes (patches `001` and `004` of `patches-15.x`) when its GCC does not have them yet (15.4.0 has them).
3. **Seed configuration:** run [2.4](#24-re-validate-the-seed-configuration); review renamed/removed packages, `KERNEL_*` options and the `small_flash` defaults of `config/Config-kernel.in` (`-Os`, no swap) and `config/Config-build.in` (no PIE).
4. **Kernel fragment and `TRIM_UNUSED_KSYMS`:**
    * a new kernel version gets a new `config-<version>` of the target: check every line of the fragment ([2.5](#25-build-and-check-the-kernel-configuration)), regenerate the symbol whitelist, and check `dmesg` for `Unknown symbol` in QEMU and on the router;
    * `target/linux/generic/hack-*/301-0[12]-…` (MIPS modules next to the kernel, without long calls) must still exist, or built-in modules become faster than loaded ones and the choice of [RESEARCH.md section 3](RESEARCH.md#3-size-of-the-kernel) has to be measured again.
5. **VPN modules and L2TP** ([RESEARCH.md section 13](RESEARCH.md#13-vpn-wireguard-and-amneziawg)):
    * `KernelPackage/wireguard`, `KernelPackage/l2tp` and `KernelPackage/pppol2tp` in `netsupport.mk` (the build drops their `AUTOLOAD`);
    * the `amneziawg` feed in `feeds.conf.default`: pinned, and its module is built outside the kernel tree, so a newer commit may need new symbols in the whitelist ([2.5](#25-build-and-check-the-kernel-configuration));
    * WireGuard and AmneziaWG still load only when a tunnel is created;
    * `/lib/netifd/proto/l2tp.sh` still starts `xl2tpd` itself (patch `0003` makes `boot()` a no-op), and `l2tp_ppp` still loads on demand through the socket alias `net-pf-24-proto-1`.
6. **MIPS16 and flags:** `CONFIG_USE_MIPS16` in `toolchain/Config.in` (`build.sh` turns it off) and `CPU_TYPE:=24kc` of the subtarget.
7. **mt76:** the new `PKG_SOURCE_VERSION`; drop the `03xx` patches it contains ([2.2](#22-merge-the-new-tag)), the own mt7603 sensitivity fix once `mt7603_false_cca_check()` starts from a sensitivity of 0. Re-check the selection of [RESEARCH.md section 6](RESEARCH.md#6-wi-fi-driver-fixes-from-mt76-master) against the new master. After flashing, repeat the power save and sensitivity tests.
8. **Wi-Fi supplicant:**
    * the `wpad-basic-mbedtls` variant (WPA2/WPA3, 802.11r/w) still exists in `package/network/services/hostapd/Makefile` and reports SAE to `hostapd -vsae`, which `77_wireless` asks;
    * the drivers still allow a client and access points on one radio (`num_different_channels`, interface limits in `mt7603/init.c` and `mt76x02_util.c`).
9. **Default packages:** `DEFAULT_PACKAGES` in `include/target.mk` and `target/linux/ramips/mt76x8/target.mk` — a new default package (an HTTPS client, a package manager) has to be removed in the seed again.
10. **busybox:**
    * `ntpd` with `FEATURE_NTPD_SERVER`, no `telnetd`;
    * the applets the seed turns off (`brctl`, `mkswap`, `swapon`, `swapoff`, `taskset`) still unused by the scripts of the image (`hwclock` stays for `/etc/init.d/system`);
    * an `ip` applet that netifd's WireGuard handler accepts (`wireguard-tools` still depends on `+!BUSYBOX_CONFIG_IP:ip`).
11. **travelmate, DoH:**
    * the dependencies of travelmate: `curl`, `ca-bundle`, the TLS backend of libcurl. The seed turns off zlib, FTP and `file://` of libcurl, which pulled in `zlib`; travelmate's calls of `curl` must still need none of them. HTTP/2 with `libnghttp2` stays on for DoH;
    * `dhcp_backup()` of the https-dns-proxy init, which `feeds-patches/packages/0001-…` changes (drop the patch once upstream tests that the backup exists), and the options of https-dns-proxy that the defaults script sets.
12. **Wi-Fi in the flowtable** ([RESEARCH.md section 8](RESEARCH.md#8-routing-acceleration-and-iptv)):
    * with software offloading fw4 still puts the devices of the zones into the flowtable (`resolve_offload_devices()` in `fw4.uc`), not the ports of `br-lan`;
    * `/etc/hotplug.d/iface/20-firewall` still reloads the firewall on `ifup`;
    * otherwise a recreated Wi-Fi interface drops out of the flowtable on kernels before 6.16, and the build needs the hotplug script of openwrt-ax3200 (`20-firewall-wifi`). Verify: after `wifi down; wifi up`, `nft list flowtable inet fw4 ft` still lists `br-lan`.
13. **Defaults script:**
    * the line `OPENWRT_RELEASE="…"` of `/usr/lib/os-release` (`package/base-files/files/usr/lib/os-release`), which it extends by the release, is still the source of the firmware version of LuCI's Overview (`ubus call system board`);
    * the UCI options `99-a5v4-defaults` sets: `firewall` `flow_offloading` and `drop_invalid`, `dropbear` `Interface`, the stock policies `REJECT` of the defaults and of the WAN zone, `system.ntp.enable_server`, travelmate, `https-dns-proxy` `dnsmasq_config_update`, `force_dns` and `conn_loss_time`;
    * the modes of `/etc/dropbear` and `/etc/dropbear/authorized_keys`: dropbear 2026.95 refuses root's key login when either can be written by the group or others, so `99-a5v4-defaults` takes these write permissions away on every flash; the bench check `t_key_login` logs in with publickey forced and reads the auth in `logread`;
    * `dhcp.lan.dhcp_option` with the value `42,0.0.0.0`: `man dnsmasq` (`--dhcp-option`) still says `The special address 0.0.0.0 means "the address of the system running dnsmasq"`, and a non-forced option is still sent only to clients that ask for it (the `--dhcp-option-force` entry);
    * the `wireless` options of `77_wireless`, and what tells it a new installation: `wifi config` (`lib/wifi/mac80211.uc`) still creates `default_radio<N>` as a disabled access point `OpenWrt` with the encryption `none` and an empty key on 2.4 and 5 GHz, and `/sysupgrade.tgz` still exists while the `uci-defaults` run (`80_mount_root`, `/etc/init.d/done`).
14. **Decisions taken by measurement** ([RESEARCH.md](RESEARCH.md)): the profile of the programs, the hardening options, `JUMP_LABEL`, GRO and threaded NAPI. A new kernel, compiler or mt76 can change their outcome; repeat the measurement when one of them changes.
15. **Budget:** [Appendix B](#appendix-b-flash-and-ram-budget-check) against the last release of the old series.
16. **SPI flash clock:**
    * patch 951 still applies in `spi_nor_probe()` after the dirmaps and before `mtd_device_register()`, with `nor->id` and `nor->sfdp`;
    * `spi-mt7621` still takes the clock of a message from `spi->max_speed_hz` and divides 193.3 MHz by a whole number;
    * after flashing, `dmesg | grep spi-nor` shows `c84017 (SFDP CRC-32 8d73ddc9): up to 65000000 Hz, 131072 bytes read the same` on the test unit.
17. **GRO and threaded NAPI:**
    * patch 601 still applies to `register_netdevice()` (`make target/linux/refresh`);
    * no driver of the image turns GRO on by itself (the QEMU bench checks `eth0`, the Wi-Fi access point and client and `wg0`; on the router, the commands of [Appendix C](#appendix-c-on-device-verification)), and a device section with `gro '1'` still turns it on (bench);
    * `eth0` still has `/sys/class/net/eth0/threaded` when the init script runs (`START=11`); if netifd gets an option for threaded NAPI, use it instead of `a5v4-threaded-napi`.
18. **Firmware updates from LuCI** (`luci-app-fwupdate`, [RESEARCH.md section 17](RESEARCH.md#17-firmware-updates-from-luci)):
    * `curl` with `ca-bundle` is still in the image and reaches GitHub: on the router, `curl -fsSL -o /dev/null https://github.com/Dreyk007/openwrt-ax3200/releases/latest/download/sha256sums` (a release asset, redirected over HTTPS to another host) succeeds, and the launcher and `fetch.uc` of the module still treat the exit codes as no connection;
    * LuCI's Overview page still loads `view/status/include/*.js` and calls `load()` of each include on every refresh (`luci-mod-status`, `view/status/index.js`), and LuCI still puts the calls of one refresh into one JSON-RPC batch;
    * `feeds/luci/luci.mk` still calls `Build/Prepare/<package name>` after it copies `root/` into the build directory: the package writes `build.json` there, fills `defaults.uc` and chooses `menu.d` (the bench checks the support link, the menu and the rollback list);
    * `+FWUPDATE_SELF_UPDATE:usign` still selects `PACKAGE_usign` in Kconfig (`select PACKAGE_usign if FWUPDATE_SELF_UPDATE`; `.config` is not read while packages are scanned, so an `ifeq` on it would not become a dependency); `usign` still verifies the package manifest (`usign -V -m -x -P`) and the host `usign` still signs the package during the release;
    * the menu of the build is the top-level `admin/a5v4` (title from `FWUPDATE_MENU`; without a title the page goes under *System* at order 71) and `admin/system/fwupdate` is an alias; the rpcd plugin, ACL, the loader views and the preload class of the module are unchanged in LuCI's loader;
    * `ubus call system validate_firmware_image '{"path":"…"}'` and `sysupgrade -T` still check an image without writing it, and `sysupgrade` without `-n` still keeps `/etc/config` (`/etc/config/fwupdate` is no conffile of its own);
    * `MemAvailable` still leaves out up to half of the file cache (`si_mem_available()` in `mm/show_mem.c`), `/proc/sys/vm/drop_caches` is still writable, and the freed pages still reach `MemAvailable` within the 60 s the download waits (on the router: drop the cache and read `MemAvailable` every few seconds);
    * the bench checks of the updater pass (a malta image is refused by `sysupgrade -T`, since malta has no `platform_check_image`; the module's self-update and rollback run against throwaway keys and a test server in the bench).
19. **WAN link watch** (`a5v4-wan-watch`, [RESEARCH.md section 18](RESEARCH.md#18-wan-link-watch)):
    * `rt3050-esw` (`esw_rt3050.c`, `rt3050_esw_has_carrier()`) still sets `eth0`'s carrier from all ports ORed together, so `eth0.2` keeps carrier when the WAN port drops while any LAN port has link (drop `a5v4-wan-watch` once OpenWrt moves `mt76x8` to DSA, which gives each port its own netdev and carrier);
    * `swconfig dev switch0 port <p> get link` still prints `link:up` when the port has link, and `/etc/board.json` still lists the switch CPU port under `switch.<sw>.ports[@.device='<dev>'].num`;
    * the WAN is still configured as a switch VLAN (`eth0.<N>` matching a `switch_vlan`'s `vid` or `vlan` with untagged WAN port(s) and tagged CPU port);
    * `ifup` still restarts the DHCP client (`udhcpc`), `odhcp6c` and `pppd` on the WAN interfaces, and netifd's host dependency still tears down and brings back L2TP over a DHCP WAN when `wan` restarts (checked in the QEMU bench).
20. **watchcat:** `watchcat.init` still starts nothing without a `watchcat` section, and `luci-app-watchcat` still adds one (`addremove`); the files of `files/` still override a package's `/etc/config` file in the image.
21. **Carried until upstream has it** ([1.2](#12-carried-until-upstream-has-it)): replace each change the new series carries in its upstream form, and compare the behaviour.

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
git merge-tree --write-tree --name-only HEAD v25.12.8

# Proxy for a future update of a similar size: replay an older upstream range in reverse.
# Conflicts appear exactly where those upstream changes overlap with the fork's changes.
git merge-tree --write-tree --name-only --merge-base=v25.12.7 HEAD v25.12.6   # size of one point release
git merge-tree --write-tree --name-only --merge-base=v25.12.7 HEAD v25.12.0   # whole series so far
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
ls -ld /etc/dropbear /etc/dropbear/authorized_keys 2>/dev/null  # no group or other write (99-a5v4-defaults)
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
# Debug image only (it has debugfs): the reset causes of the 2.4 GHz radio, "Broadcast TXS timeout" among
# them (0347); a release image shows the recovery only by its effect
cat /sys/kernel/debug/ieee80211/phy0/mt76/reset

# Firmware updates (luci-app-fwupdate)
cat /etc/a5v4_release                          # RELEASE (the tag of a release build), REPO, COMMIT
pgrep -f '^/bin/sh /usr/libexec/fwupdate-daemon'   # the checker, asleep between checks
/usr/libexec/fwupdate check; echo $?; cat /tmp/fwupdate/status.json   # 0: the latest release on GitHub
/usr/libexec/fwupdate updater status           # active updater package, cache, bad marks
/usr/libexec/fwupdate selftest; echo $?        # 0: the updater code loads and the state files read
ubus call luci.fwupdate status                 # off, installed, build, status, download, settings, support
cat /usr/share/luci/menu.d/luci-app-fwupdate.json   # top-level Archer A5 / C50 v4, alias admin/system/fwupdate
ls /usr/share/fwupdate/keys 2>/dev/null        # public keys of the updater package, when PUBKEYS is set

# WAN link watch (a5v4-wan-watch)
pgrep -af '^/bin/sh /usr/libexec/a5v4-wan-watch'   # watch switch0 0 wan wan6 15 (or idle without a switch WAN)
/usr/libexec/a5v4-wan-watch detect                 # switch0|0|wan wan6 on the default layout
swconfig dev switch0 port 0 get link               # port:0 link:up ...
logread -e a5v4-wan-watch                          # empty after a normal boot; logs restarts on link recovery

# Services
ps w | grep '[n]tpd'                           # ntpd with -l (NTP server)
uci get dhcp.lan.dhcp_option                   # 42,0.0.0.0: the NTP server announced over DHCP, sent only to clients that ask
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
LAST=<the last commit checked>
git -C ../openwrt-ax3200 log --reverse --format='%h %ad %an | %s' --date=short $LAST..origin/xq-25.12
```

For each commit:
* **Not for this router:** MT7915, MT7622, the PPE and WED (HFO), UBI and the flash layout of the AX3200, the package manager and the restore of packages, `uclient-fetch` (not in this image).
* **A cherry-pick of `openwrt-25.12`** for a package of this image: check that the change is not here yet (`git -C ../openwrt-ax3200 show <commit> | git apply --check`), then take the upstream commit with its author: `git cherry-pick -x <hash in openwrt-25.12>` (its message names it). It joins the cherry-picks to drop with the next minor release (section 1.1).
* **Its own fixes, features and documents:** what fits this router goes to the owner as a candidate, with its cost; the contents of the image change only with the owner's approval ([AGENTS.md](AGENTS.md#rules)).

Then note the last commit checked and the candidates in the build's work list, outside the repository.
