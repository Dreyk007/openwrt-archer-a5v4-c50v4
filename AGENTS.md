# AGENTS.md

Guidance for AI coding agents (and people) working on this repository.

**Documentation, read by topic:**
- `README.md`, `README.ru.md`: what the build does, for users; `BUILDING.md`, `BUILDING.ru.md`:
  building and releasing, for people who build the firmware themselves.
- `UPGRADING.md`: every file the fork adds or changes (1.1), what waits upstream and when to drop
  the fork's copy (1.2), moving to a new OpenWrt release (2, 3), the budget and the checks on the
  router (appendices B, C).
- `RESEARCH.md`: the measurements and source checks behind the defaults, a section per topic, each
  ending with its decision. Do not propose a rejected option again without new data.
- `FORKING.md`, `FORKING.ru.md`: what a fork of this repository changes and sets for its own releases.

OpenWrt's own `.github/llm-review-rules.md` applies to patches. This file only adds what those
documents do not cover.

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
  into the table in `UPGRADING.md` section 1.1, a change sent upstream or carried until upstream
  has it into section 1.2, a new assumption about upstream into the checklist in section 3.6.
- **The owner's devices:** flashing, rebooting or changing the configuration of the owner's
  router needs the owner's explicit OK for each step. Say what the step does (reboot, minutes
  without network) before asking. Before the first flash of a unit, its full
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
  (malta/le with the same `mipsel_24kc` programs, `-cpu 24KEc -m 64`). `--official` boots the
  official malta image, `--shell` leaves a shell on the LAN side, `--hook <file>` runs a bash
  snippet with the bench's helpers instead of the tests (`con` reaches the router's serial
  console). `--internet` connects the WAN side to the real internet (through the container's own
  uplink; forwarded destinations in private and special-use ranges are dropped and no IPv6 is
  forwarded) and runs the checks that need it; without the flag the bench stays offline. A new
  feature gets its check in the bench. If the router stops answering after an
  iperf3 load, `tmp/qemu-bench/silent-<check>.txt` holds its program counter and its state.
- **Wi-Fi defaults on the bench:** `mac80211_hwsim` radios come up on 6 GHz, where `wifi config`
  writes the encryption `owe`, and `77_wireless` leaves such networks alone as it should (the
  router has no 6 GHz). The bench compares the first boot with a fresh `wifi config`, checks that
  the script creates the missing config itself with `wifi config`, and builds the stock networks
  of 2.4 and 5 GHz by running `mac80211.uc` on a `board.json` cut to `2G`/`5G` (no values are
  written by hand); the defaults and the kept settings are checked on those, by hand and across
  two more boots (one with a settings archive made by `sysupgrade -b`).
- QEMU cannot show speed (TCG emulation), the radios, the switch or the flash layout; those are
  tested on the router. Nor the order of the boot for `eth0`: on malta it comes from a module
  (`pcnet32`) after procd starts, on the router from a built-in driver before, so a hotplug script
  for `eth0` runs on the bench and never on the router; set such things from an init script.
- On malta the first `-nic` is the onboard card (PCI slot `0x0b`, IRQ 11) and becomes `eth0`, so
  the bench passes the LAN card first. The WAN card sits in slot `0x14` (IRQ 10): two cards on one
  IRQ stop getting interrupts under load (`RESEARCH.md`, Method and sources).
- The `--qemu` and router builds share one tree: `build.sh` rewrites `.config` from the seed every
  time. They also share `staging_dir/target-mipsel_24kc_musl`, so the mac80211 headers come from the last
  build. A router build whose debugfs setting differs from the last build's (`--dev` after a QEMU or
  release build, or the reverse) compiles mt76 against the wrong `struct` layout, and the radios do
  not probe (`-ENOMEM`, seen 2026-11-07). Before a router build, check that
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

The build's own LuCI app, `luci-app-fwupdate`, is the shared updater module of openwrt-ax3200
(`package/a5v4/luci-app-fwupdate`); any other follows its layout: a JS view, an rpcd ucode plugin
in `root/usr/share/rpcd/ucode/<name>.uc` returning `{ 'luci.<name>': methods }`, `menu.d`,
`acl.d`, `po/templates/*.pot` and `po/ru/*.po` (the image carries LuCI in Russian and English).

- The updater module is set up only through the `CONFIG_FWUPDATE_*` options of `a5v4.config`
  (`ID`, `NAME`, `MENU`, `PROTECTED`, `PACKAGES`, `SUPPORT_URL`, `SELF_UPDATE`, `CACHE`,
  `MEMCHECK`, `ROLLBACK_MIN`, `PUBKEYS`) and names no device; its `README.md` describes the
  options, the core and the updater package, the keys and API level 1. The page is the top-level
  menu *Archer A5 / C50 v4* → *Build updates* (`admin/a5v4/fwupdate`), with
  `admin/system/fwupdate` as a hidden alias. Differences openwrt-ax3200 needs go back to it as
  patches with its `package/ax3200/...` paths; how to take a newer version of the module:
  `UPGRADING.md` 2.8.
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

Changes waiting upstream, and when to drop the fork's copy: `UPGRADING.md` section 1.2. Update it
when a status changes. The README section *Sent Upstream* says only what was sent and where: no
review or waiting statuses, only a note once a change is merged.

## Working with the owner

- Plan larger features first and get the plan approved.
- Report what actually happened, including failed steps and results that contradict an earlier
  conclusion.
