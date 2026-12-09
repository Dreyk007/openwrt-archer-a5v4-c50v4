# AGENTS.md

Guidance for AI coding agents (and people) working on this repository.

**Read the documentation first:** `README.md` and `README.ru.md` (for users), `UPGRADING.md` (every file this fork adds or changes, and how it is ported to a new
OpenWrt release), `RESEARCH.md` (the measurements and source checks behind the defaults; each
section ends with its decision, so do not propose a rejected option again without new data) and
`TODO.md` (what is still to be checked and measured, open
decisions, patches to drop once upstream has the fix, deferred candidates). `BUILDING.md` and
`BUILDING.ru.md` describe the build for people who build the firmware themselves. OpenWrt's own
`.github/llm-review-rules.md` applies to patches. This file only adds what those documents do not
cover.

The build follows [openwrt-ax3200](https://github.com/Dreyk007/openwrt-ax3200), a sibling build for
the Xiaomi AX3200: the same structure of the documentation and the same way of working. Its
decisions do not carry over by themselves. This router has 8 MiB of flash, 64 MiB of RAM, one MIPS
core, no hardware NAT and no package manager in the image.

## Rules

- **The owner approves the contents of the image.** No package, kernel option or feature goes in
  or out without the owner's approval, given with its measured cost and what is lost
  (`RESEARCH.md` section 10 lists what is approved so far).
- **Measure before changing a default**, and record the setup, method, numbers and decision in
  `RESEARCH.md`.
- **Every change states its flash and RAM cost.** The firmware partition is 7616 KiB, and what the
  image does not use is all the room for settings. Record the size of the image, of `root.squashfs`
  and of the kernel before and after a change ([UPGRADING.md appendix B](UPGRADING.md#appendix-b-flash-and-ram-budget-check)).
- **Threat model:** attacks from the WAN and from Wi-Fi clients that are not authorised; the LAN
  and authorised Wi-Fi clients are trusted. Judge protections and their removal by it
  (`RESEARCH.md` section 9).
- **Keep the documentation of the fork complete:** a new file or an edit of an upstream file goes
  into the table in `UPGRADING.md` section 1.1, a new assumption about upstream into the
  checklist in section 3.6.
- **The owner's devices:** flashing, rebooting or changing the configuration of the owner's
  router needs the owner's explicit OK for that step. Before the first flash of a unit, its full
  flash dump must exist: every partition of [RESEARCH.md section 1](RESEARCH.md#1-hardware-flash-layout-and-installation)
  (`cat /dev/mtdN` on OpenWrt, a programmer on the stock firmware).
- **No secrets in the repository:** addresses, user names and keys of the owner's machines and
  networks stay out of the files and commit messages.

## Building and testing

- Builds run on a build PC in a Docker container (`docker/Dockerfile`, `debian:testing`):
  `docker/run.sh ./build.sh --ccache`, on an ext4 file system (not on an NTFS volume, which
  breaks the OpenWrt build). The programs are always built with the flags of the releases (`-O2`
  for the 24KEc, no MIPS16; `RESEARCH.md` section 5). `--seed reference.config` builds the official
  package set with these flags, for size comparisons. A full build takes long: run it in the
  background and check its log.
- **QEMU first.** Every image is tested on the QEMU bench before it goes to the router:
  `docker/run.sh ./build.sh --qemu --ccache`, then `docker/run.sh --bench tests/qemu/bench.sh`
  (malta/le with the same `mipsel_24kc` programs, `-cpu 24KEc -m 64`; `--official` boots the
  official malta image, `--shell` leaves a shell on the LAN side, `--hook <file>` runs a bash
  snippet with the bench's helpers instead of the tests, for debugging; it can also use `con`,
  the serial console of the router). If the router stops answering after the iperf3 load of
  the flow offloading checks, `tmp/qemu-bench/silent-<check>.txt` holds its program counter and
  its state from the serial console. A new feature gets its
  check in the bench. QEMU cannot show speed (TCG
  emulation), the radios, the switch or the flash layout; those are tested on the router. The
  checks are listed in `TODO.md`. Nor the order of the boot for `eth0`: on malta it comes from a
  module (`pcnet32`) after procd starts, on the router from a built-in driver before, so a hotplug
  script for `eth0` runs on the bench and never on the router; set such things from an init script.
- On QEMU's malta the first `-nic` is the onboard card (PCI slot `0x0b`) and becomes `eth0`; the
  bench passes the LAN card first. The WAN card sits in slot `0x14` (IRQ 10): two cards on one IRQ
  stop getting interrupts under load (`RESEARCH.md`, Method and sources). The `--qemu` and router builds share one tree: `build.sh`
  rewrites `.config` from the seed every time.
- They also share `staging_dir/target-mipsel_24kc_musl`, so the mac80211 headers come from the last
  build. A router build whose debugfs setting differs from the last build's (`--dev` after a QEMU or
  release build, or the reverse) compiles mt76 against the wrong `struct` layout, and the radios do
  not probe (`-ENOMEM`; the debug image T1-b, 2026-11-07). Before a router build, check that
  `CPTCFG_MAC80211_DEBUGFS` in
  `staging_dir/target-mipsel_24kc_musl/usr/include/mac80211-backport/backport/autoconf.h` is defined
  for `--dev` and absent otherwise; if it is not, remove
  `build_dir/target-mipsel_24kc_musl/linux-ramips_mt76x8/mac80211-regular` and `…/mt76-*` first.
- A single package: `make package/<name>/compile` after `make defconfig` with the package
  selected. LuCI apps build through `feeds/luci/luci.mk`, so the feeds must be installed.
- The image has no package manager, so a package cannot be installed on the router. To test one
  without reflashing, unpack the `.apk` on the build host with the host `apk`
  (`staging_dir/host/bin/apk extract`), copy the files with `scp -O` and restart the service; a
  reboot or a sysupgrade brings back the image's files. Measurement tools (`iperf3`, `ethtool`)
  go to `/tmp` the same way. Otherwise flash a test image.
- **Kernel modules:** with `TRIM_UNUSED_KSYMS` a module only loads into the kernel it was built
  with, and only if every symbol it needs is in the whitelist. After a change of the kernel or of a
  module, check `dmesg` for `Unknown symbol` and that `lsmod` lists all Wi-Fi modules.
- **Kernel options:** OpenWrt applies its `CONFIG_KERNEL_*` options and the `KCONFIG` of the
  selected `kmod-*` packages after the target configuration and `env/kernel-config`. Check the
  final `build_dir/target-*/linux-ramips_mt76x8/linux-*/.config`, not the fragment.
- **Diagnostics** need the debug image, `./build.sh --dev` (never released): debugfs of the
  kernel, mac80211 and mt76, kernel symbols (`/proc/kallsyms`, `/proc/<pid>/stack`), SysRq, perf
  events and tracepoints, reports of hung tasks (60 s), soft lockups and stalled workqueues, all
  kernel symbols exported; `kprof`, `udpblast`, `ethtool`, `iperf3` and the scripts of
  `tests/router` (`/usr/share/a5v4-diag`) are in the image, `perf`, `tcpdump` and `strace` are
  built as packages for `/tmp`. It leaves out AmneziaWG to keep room for the settings. The `vmlinux` with
  debug information stays in the build tree to decode stack traces.
  `/sys/kernel/debug/ieee80211/phy0/mt76/radio` shows the sensitivity and the false CCA counts of
  the 2.4 GHz radio.
- **RAM of the debug image:** about 12 MB available instead of 18. Every MB in `/tmp` comes out of
  the page cache, and below about 6 MB the router re-reads its programs from the flash (10 MHz SPI,
  1 MiB squashfs blocks) and spends the CPU on that. A program in the image costs only the pages
  it runs; one in `/tmp` stays in RAM whole. So `perf` (6 MB unpacked, 2 MB compressed, too large
  for the flash) stays out; profile with `kprof` and load Wi-Fi with `udpblast`. To try a change of
  them without a new image, build them with the toolchain of the tree in the container:
  `export STAGING_DIR=$PWD/staging_dir; staging_dir/toolchain-mipsel_24kc_gcc-*_musl/bin/mipsel-openwrt-linux-musl-gcc
  -O2 -march=24kec -s -o tmp/kprof tests/router/kprof.c`.
- **The 5 GHz TX path** (`RESEARCH.md` section 12) was measured with a debug series kept in
  `tests/mt76-debug`: the versions of `0328`–`0331` with debugfs switches on `phy1`
  (`tx_skip_idle`, `tx_no_reread`, `tx_skip_complete_stat`, `tx_skip_napi_stat`), `0332`
  (`tx_wb_mode`, dropped) and the counters of `0399` (`mt76/tx_reads`). For such an image remove
  `package/kernel/mt76/patches/0328-*` … `0331-*`, copy `tests/mt76-debug/*.patch` there and build
  with `--dev`; never commit or release that state. With it: `autolab.sh` (A/B sessions by the
  switches, with `iperf-phone-auto.sh` and `iperf3-server.cmd` as clients), `run24.sh` (a 24-hour
  guard that turns the switches off on a problem), `csa_round.sh` (a channel switch under load) and,
  on the host, `irqsum.py` (a summary with the spread rule). The phone's address is a parameter
  (`PMAC`); keep site data out of the repository.
- The Ethernet ports are 100 Mbit/s: wired throughput tests only show the CPU load at line rate.
  The CPU-bound paths are Wi-Fi ↔ Wi-Fi, Wi-Fi client (WISP) ↔ LAN and WireGuard.
- If the agent reaches the router over Wi-Fi, start commands that restart Wi-Fi detached on the
  router, or the session dies with the link. The same holds for the WISP client: a scan of the
  client interface stops the access points of that radio.
- `pkill -f <pattern>` kills the shell that runs it when the pattern is part of its own command
  line (e.g. `ssh host 'pkill -f …'`); keep a PID file instead.
- Recovery: UART next to the Ethernet ports (115200 8N1), `4` at boot for the U-Boot console, TFTP
  recovery with `tp_recovery.bin` from `192.168.0.66` ([RESEARCH.md section 1](RESEARCH.md#1-hardware-flash-layout-and-installation)).

## LuCI and ucode

The build's own LuCI app, `luci-app-fwupdate`, follows the layout of `luci-app-tuning` in
openwrt-ax3200, and so should any other: a JS view, an rpcd ucode plugin in
`root/usr/share/rpcd/ucode/<name>.uc` returning `{ 'luci.<name>': methods }`, `menu.d`, `acl.d`,
`po/templates/*.pot` and `po/ru/*.po` (the image carries LuCI in Russian and English).

- rpc calls time out: run anything that touches the network in the background
  (`(cmd) </dev/null >/dev/null 2>&1 &`) and let the page poll a status file. An rpcd plugin waits
  for the commands it runs, and rpcd answers nothing else meanwhile.
- `E('p', E('a', …))` renders an empty `<p>`: a single element as the second argument is taken
  for the attributes. Write `E('p', {}, E(…))` or pass an array.
- ucode: a syntax check is `ucode <file>` on the router; an rpcd plugin loads with
  `ucode -e 'loadfile("<file>")()'`.
- LuCI caches the menu tree per session in the browser: a renamed menu entry shows after the next
  login.

## Writing for users

- Plain language for users. Implementation details (patch numbers, file paths, how something was
  fixed, internal tooling) belong in `UPGRADING.md` and `RESEARCH.md`, not in the README.
- The README is impersonal and general: a client rather than the phone of a test, nothing about the
  test site (its ISP, its devices). Each installation case leads with the one checked way, and its
  steps carry what they need (getting the file onto the router); an unchecked alternative goes under
  a spoiler (`<details>`) with its source.
- `README.md` and `README.ru.md` change together, and so do `BUILDING.md` and `BUILDING.ru.md`. A
  change of `build.sh`, the bench or the build files updates both BUILDING files.
- `BUILDING.md` and `BUILDING.ru.md` hold only the steps of the one way that works: no alternatives,
  options or explanations of why. Options are in `build.sh --help`; details belong in this file,
  `UPGRADING.md` and `RESEARCH.md`.
- The firmware is published on GitHub and in the 4pda thread of the Archer A5: users install it
  from the stock firmware, without a package manager afterwards. Spell out what the build leaves
  out and what each setup (WISP, WireGuard) needs; IPTV over multicast is not supported (`RESEARCH.md`
  section 8).
- UI texts: say what happens and what it costs, with measured numbers where there are some.
- Code comments are in English only.

## Commits

- Work on `a5v4-25.12`. Commit messages: `<area>: <what>` (`build:`, `docs:`, `mt76:`,
  `ramips:` …), a body that explains why, with measurements (sizes!) where they matter.
- Commits in this fork carry no AI attribution trailers (no `Co-Authored-By`). They are signed
  with the owner's key through the repository's git configuration; do not bypass it.
- Combine related commits before they are pushed. Push only when the owner asks; never rewrite
  pushed history without the owner's explicit OK.

## Upstream contributions

- Fixes that matter beyond this device go upstream: kernel and OpenWrt patches to
  openwrt/openwrt, Wi-Fi driver fixes to openwrt/mt76 and linux-wireless, LuCI fixes to openwrt/luci.
- Prepare them on separate branches from the upstream branch, authored under the owner's real
  name (OpenWrt does not accept pseudonyms), with `Assisted-by: LLM` and a sentence in the PR
  that discloses the AI assistance. The agent never adds `Signed-off-by` and never sends or opens
  anything: the owner reviews, signs off and submits.
- A patch file submitted to OpenWrt starts with a `From <sha> Mon Sep 17 00:00:00 2001` line, or
  its bot flags it. Check commits with OpenWrt's formality checker
  (`openwrt/actions-shared-workflows`, `check_formalities.sh`) before they are submitted. A
  stable-branch backport (`[25.12]`) follows the merge in main and carries
  `(cherry picked from commit …)`.

Waiting upstream (update this list when one is merged or closed, and drop the fork's copy as
`TODO.md` describes):

| Change in this fork | Submitted as |
|---|---|
| mt7603: let the dynamic sensitivity start from 0 (own fix, `RESEARCH.md` sections 6 and 12) | [openwrt/mt76#1198](https://github.com/openwrt/mt76/pull/1198), opened 2026-11-28; v2 on 2026-12-07, with the bounds of Chen Minqiang's version |
| ramips: rt3050-esw: keep the WAN port disabled until it is configured (`RESEARCH.md` section 1) | not submitted: commented in openwrt/openwrt#25123 on 2026-11-23; the DSA driver of the MT7628 switch removes the leak, so no own pull request (`TODO.md`, When upstream merges) |
| https-dns-proxy: keep the backup of an empty dnsmasq server list (`feeds-patches/packages/0001-*.patch`, `RESEARCH.md` section 14; shared with openwrt-ax3200) | closed on 2026-11-26 in favour of [mossdef-org/https-dns-proxy#13](https://github.com/mossdef-org/https-dns-proxy/pull/13) (the same fix in the package's upstream; was [openwrt/packages#31416](https://github.com/openwrt/packages/pull/31416)) |
| luci-mod-network: a DFS checkbox for automatic channel selection (`feeds-patches/luci/0001-*.patch`, the upstream commit since 2026-11-26; `RESEARCH.md` section 19; shared with openwrt-ax3200) | [openwrt/luci#9295](https://github.com/openwrt/luci/pull/9295), merged into master 2026-11-23 (`8cbf099781`) and into `openwrt-25.12` 2026-11-26 (`0ffd555907`) |
| xl2tpd: build with GCC 15 (`feeds-patches/packages/0002-*.patch`, shared with openwrt-ax3200) | fixed in master by others: [openwrt/packages#31377](https://github.com/openwrt/packages/pull/31377) (1.3.20, merged 2026-11-21); not in `openwrt-25.12` |
| ramips: ethernet: ralink: delay interrupt, set by `ethtool -C` (`RESEARCH.md` section 12) | [openwrt/openwrt#26995](https://github.com/openwrt/openwrt/pull/26995), opened 2026-11-28 (from the branch `pr/ralink-eth-delay-int` of `Dreyk007/openwrt-ax3200`, the account's fork of openwrt) |
| mt76x02: fewer register reads in the 5 GHz TX path (`0328`–`0331`, `RESEARCH.md` section 12) | `0328` as [openwrt/mt76#1193](https://github.com/openwrt/mt76/pull/1193) and `0329`–`0331` as [openwrt/mt76#1194](https://github.com/openwrt/mt76/pull/1194), both opened 2026-11-26; #1194 v2 on 2026-12-07 (`0330` by the packet ID alone) |
| mt76: a fresh survey of the operating channel at a scan (`0334`, `RESEARCH.md` section 19; shared with openwrt-ax3200) | [openwrt/mt76#1191](https://github.com/openwrt/mt76/pull/1191), opened 2026-11-23 |
| net/skbuff: no `BUG()` on bad arguments to `pskb_expand_head()` (`target/linux/ramips/patches-6.12/978-*.patch`, shared with openwrt-ax3200) | submitted by neither build: net-next `c7d8bc3dd511`, not marked for stable; drop it on a kernel that has it (`UPGRADING.md` 1.3) |
| ppp, pppoe and flowtable backports (`target/linux/ramips/patches-6.12/979-*.patch` … `987-*.patch`, shared with openwrt-ax3200) | submitted by neither build: Linux mainline commits; drop each on a kernel that has its commit (`UPGRADING.md` 1.3) |
| netifd: pppd ends its session when netifd stops (`package/network/config/netifd/patches/0001-*.patch` … `0006-*.patch`, shared with openwrt-ax3200) | submitted by openwrt-ax3200: a backport of six netifd commits of 2026-10 to `openwrt-25.12` (decided 2026-11-28) |
| https-dns-proxy 2026.10.19 (`feeds-patches/packages/0004-*.patch`, shared with openwrt-ax3200) | submitted by neither build: fixed in the package's repository (`63c49b4`); drop it with the package version that has it |
| https-dns-proxy: keep the DoH servers of dnsmasq across a reboot (`feeds-patches/packages/0005-*.patch`, shared with openwrt-ax3200) | submitted by openwrt-ax3200: [mossdef-org/https-dns-proxy#16](https://github.com/mossdef-org/https-dns-proxy/pull/16), opened 2026-12-07 |
| busybox: udhcpc, nslookup, tar and awk fixes (`package/utils/busybox/patches/010-*.patch` … `017-*.patch`, `101-*.patch`) | submitted by neither build: OpenWrt main `7685ee42dc` (PR #27191, busybox 1.38.0); not in `openwrt-25.12` |
| GCC 15.3.0 (five commits of OpenWrt main; the first three shared with openwrt-ax3200, the two ext-dce fixes only here) | submitted by neither build: in OpenWrt main, not in `openwrt-25.12`; drop on a series whose GCC has the ext-dce fixes (15.3.0 with `001` and `004`, or 15.4.0; `UPGRADING.md` 1.3) |
| Default Wi-Fi settings at build time (`PACKAGE_MAC80211_*`, `77_wireless`; shared with openwrt-ax3200) | not submitted: a feature of the tree openwrt-ax3200 is based on (`UPGRADING.md` 1.3) |

## Working with the owner

- Plan larger features first and get the plan approved.
- Tests on the owner's devices go step by step, each with the owner's consent; say what a step
  does (reboot, minutes without network) before asking.
- Report what actually happened, including failed steps and results that contradict an earlier
  conclusion.
