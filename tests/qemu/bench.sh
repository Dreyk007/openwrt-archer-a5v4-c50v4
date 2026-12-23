#!/usr/bin/env bash
#
# QEMU bench of the Archer A5 v4 / C50 v4 build: boots the malta/le build of the firmware (the
# same mipsel_24kc programs and kernel options as the router) with the CPU and RAM of the router
# and two network cards, and tests it from a LAN client and a WAN side in network namespaces.
#
#   docker/run.sh --bench tests/qemu/bench.sh                # our build (build.sh --qemu)
#   docker/run.sh --bench tests/qemu/bench.sh --official     # the official malta/le image
#   docker/run.sh --bench tests/qemu/bench.sh --internet     # with the real internet behind the ISP
#   docker/run.sh --bench tests/qemu/bench.sh --shell        # stay in a shell of the LAN client
#
#   router (QEMU malta, 24KEc, 64 MiB)
#     LAN eth0 192.168.1.1 -- br-lan0 -- namespace "lan": client 192.168.1.10 (+ DHCP test)
#     WAN eth1             -- br-wan0 -- namespace "wan": the ISP 192.0.2.1 (DHCP, DNS, PPPoE
#                                         10.64.0.1, L2TP 10.65.0.1, WireGuard 10.99.0.1) and an
#                                         internet host 198.18.0.1 (iperf3)
#
# The internet host lives in 198.18.0.0/15 (RFC 2544) under an ordinary domain: dnsmasq treats
# the documentation ranges of RFC 5737 as private (the DNS rebind protection of OpenWrt drops
# answers that point there), and OpenWrt never forwards the special-use domains of RFC 6761
# (.test, .local, …; /usr/share/dnsmasq/rfc6761.conf). The ISP's DNS answers NXDOMAIN for the rest.
#
# --internet adds the container's uplink behind the ISP (198.51.100.0/30, TEST-NET-2): the wan
# side gets a default route over it, the container masquerades what arrives from the wan side and
# drops every forwarded destination in the private and special-use ranges (a filter of its own;
# IPv6 is not forwarded). The ISP's dnsmasq then forwards to public resolvers, and checks of the
# real internet run while DoH is on: reachability over HTTPS, the isolation of private networks,
# real DoH lookups, NTP with a wrong clock and the update check against GitHub. Without
# --internet nothing changes and nothing reaches the internet.
#
# A check that needs what the image does not carry (WireGuard, an NTP server switched on and
# announced over DHCP) is skipped with the reason. What QEMU cannot show: speed (TCG emulation),
# the radios (mac80211_hwsim instead), the switch and the flash layout of the router.
# Results: tmp/qemu-bench/results.txt; console.log has the serial console of the router.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
W="$REPO/tmp/qemu-bench"
VERSION="$(sed -n 's/^VERSION_NUMBER:=.*,\([0-9][0-9.]*\))$/\1/p' include/version.mk)"
OFFICIAL_URL="https://downloads.openwrt.org/releases/$VERSION/targets/malta/le"
MEM=64
SOURCE=local
SHELL_AFTER=0
HOOK=""
INTERNET=0
UI_MINUTES=""

usage() {
    echo "Usage: $0 [--official] [--mem <MiB>] [--shell] [--internet] [--hook <file>] [--ui <minutes>]"
    echo "  --official   boot the official OpenWrt $VERSION malta/le image instead of our build"
    echo "  --mem <MiB>  RAM of the virtual router (default: $MEM, as the Archer C50 v4)"
    echo "  --shell      after the tests, open a shell in the LAN namespace (the router stays up)"
    echo "  --internet   connect the WAN side to the real internet and run its checks; forwarded"
    echo "               destinations in private and special-use ranges are dropped, IPv6 is not forwarded"
    echo "  --hook <file>  instead of the tests, run a bash snippet once the network is up (debugging);"
    echo "               it can use r (a command on the router), nsx lan|wan (a command on a side),"
    echo "               check <name> <test> and the t_* tests"
    echo "  --ui <minutes>  instead of the checks: keep the twin and its release server up, with the"
    echo "               guest's LuCI forwarded to TCP 127.0.0.1:18080; see tmp/qemu-bench/ui.txt"
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --official) SOURCE=official ;;
        --mem) MEM="${2:?--mem needs a size}"; shift ;;
        --shell) SHELL_AFTER=1 ;;
        --internet) INTERNET=1 ;;
        --hook) HOOK="$(realpath "${2:?--hook needs a file}")"; shift ;;
        --ui) UI_MINUTES="${2:?--ui needs minutes}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1"; usage; exit 1 ;;
    esac
    shift
done

if [ -n "$UI_MINUTES" ]; then
    case "$UI_MINUTES" in
        *[!0-9]*|'') echo "--ui takes the number of minutes, 1 to 240."; usage; exit 1 ;;
    esac
    [ "$UI_MINUTES" -ge 1 ] && [ "$UI_MINUTES" -le 240 ] ||
        { echo "--ui takes the number of minutes, 1 to 240."; usage; exit 1; }
    { [ -z "$HOOK" ] && [ "$SHELL_AFTER" = 0 ]; } ||
        { echo "--ui cannot be combined with --hook or --shell."; exit 1; }
    [ "$SOURCE" = local ] || { echo "--ui requires the local image."; exit 1; }
fi

[ "$(id -u)" = 0 ] || { echo "Run as root with network rights: docker/run.sh --bench $0"; exit 1; }

# The bench runs as root, but tmp/ belongs to the build, which runs as the owner of the checkout:
# a root-owned tmp/ makes the build's prerequisite checks fail (they compile into tmp/).
OWNER="${HOST_UID:-$(stat -c %u "$REPO")}:${HOST_GID:-$(stat -c %g "$REPO")}"
mkdir -p "$REPO/tmp"
chown "$OWNER" "$REPO/tmp"
rm -rf "$W"
mkdir -p "$W"
RESULTS="$W/results.txt"
: > "$RESULTS"

log() { echo "[bench] $*"; }

# nft lives in /usr/sbin, which the PATH of a root shell may lack
NFT="$(command -v nft || true)"
[ -n "$NFT" ] || { [ -x /usr/sbin/nft ] && NFT=/usr/sbin/nft; }

# ---------------------------------------------------------------------------------------------
# Images: the kernel (vmlinux.elf) and the squashfs root file system on a virtual disk, so that
# the root file system sits outside the RAM as on the flash of the router.

if [ "$SOURCE" = official ]; then
    IMG_DIR="$REPO/tmp/qemu-official-$VERSION"
    mkdir -p "$IMG_DIR"
    for f in sha256sums "openwrt-$VERSION-malta-le-vmlinux.elf" "openwrt-$VERSION-malta-le-rootfs-squashfs.img.gz"; do
        [ -s "$IMG_DIR/$f" ] || curl -fsS -o "$IMG_DIR/$f" "$OFFICIAL_URL/$f"
    done
    (cd "$IMG_DIR" && grep -E "malta-le-(vmlinux\.elf|rootfs-squashfs\.img\.gz)$" sha256sums | sha256sum -c --quiet -)
    chown -R "$OWNER" "$IMG_DIR"
    KERNEL="$IMG_DIR/openwrt-$VERSION-malta-le-vmlinux.elf"
    ROOTFS_GZ="$IMG_DIR/openwrt-$VERSION-malta-le-rootfs-squashfs.img.gz"
else
    KERNEL="$(ls bin/targets/malta/le/openwrt*malta-le-vmlinux.elf 2>/dev/null | head -n 1 || true)"
    ROOTFS_GZ="$(ls bin/targets/malta/le/openwrt*malta-le-rootfs-squashfs.img.gz 2>/dev/null | head -n 1 || true)"
    if [ -z "$KERNEL" ] || [ -z "$ROOTFS_GZ" ]; then
        echo "No QEMU build in bin/targets/malta/le: run docker/run.sh ./build.sh --qemu, or use --official."
        exit 1
    fi
fi
gunzip -c "$ROOTFS_GZ" > "$W/rootfs.img"
log "Kernel: $KERNEL"
log "Root file system: $ROOTFS_GZ"

# ---------------------------------------------------------------------------------------------
# Network: two namespaces held by sleeping processes, bridged to the tap devices of QEMU.

NS_PIDS=()
ns_create() {
    unshare --net -- sleep infinity &
    echo $! > "$W/ns-$1.pid"
    NS_PIDS+=($!)
    sleep 0.2
    nsx "$1" ip link set lo up
}
nsx() {
    local ns="$1"
    shift
    nsenter --net="/proc/$(cat "$W/ns-$ns.pid")/ns/net" -- "$@"
}

cleanup() {
    set +e
    [ -f "$W/qemu.pid" ] && kill "$(cat "$W/qemu.pid")" 2>/dev/null
    for p in "$W"/*.pid; do
        [ -f "$p" ] && kill "$(cat "$p")" 2>/dev/null
    done
    for pid in "${NS_PIDS[@]}"; do kill "$pid" 2>/dev/null; done
    for l in tap-lan tap-wan v-lan v-wan br-lan0 br-wan0 v-inet; do ip link del "$l" 2>/dev/null; done
    [ -n "$NFT" ] && $NFT delete table inet bench_inet_filt 2>/dev/null
    [ -n "$NFT" ] && $NFT delete table ip bench_inet 2>/dev/null
    chown -R "$OWNER" "$W" 2>/dev/null
}
trap cleanup EXIT

for side in lan wan; do
    ns_create "$side"
    ip link add "br-${side}0" type bridge
    ip tuntap add dev "tap-$side" mode tap
    ip link add "v-$side" type veth peer name eth0 netns "$(cat "$W/ns-$side.pid")"
    ip link set "tap-$side" master "br-${side}0"
    ip link set "v-$side" master "br-${side}0"
    for l in "br-${side}0" "tap-$side" "v-$side"; do ip link set "$l" up; done
    nsx "$side" ip link set eth0 up
done

# LAN client: a static address for the management of the router; the DHCP test runs apart
nsx lan ip addr add 192.168.1.10/24 dev eth0
nsx lan ip route add default via 192.168.1.1

# WAN side: the ISP (DHCP and DNS) and a host "on the internet" behind it
nsx wan ip addr add 192.0.2.1/24 dev eth0
nsx wan ip addr add 198.18.0.1/32 dev lo
# The ISP's DNS answers only its own names; with --internet it forwards to public resolvers
# instead. Not the container's /etc/resolv.conf: it may name a private address, which the
# internet mode drops.
if [ "$INTERNET" = 1 ]; then
    DNS_UPSTREAM=(--server=1.1.1.1 --server=8.8.8.8)
else
    DNS_UPSTREAM=(--local=/#/)
fi
wan_dnsmasq_start() {
    local lo="$1" hi="$2"
    if [ -f "$W/dnsmasq-wan.pid" ]; then
        kill "$(cat "$W/dnsmasq-wan.pid")" 2>/dev/null || true
        sleep 0.5
    fi
    rm -f "$W/wan.leases" "$W/dnsmasq-wan.pid"
    nsx wan dnsmasq --no-resolv --no-hosts --interface=eth0 --bind-interfaces --listen-address=192.0.2.1 \
        --dhcp-range="$lo,$hi,255.255.255.0,1h" \
        --dhcp-option=option:router,192.0.2.1 --dhcp-option=option:dns-server,192.0.2.1 \
        --address=/openwrt-bench.net/198.18.0.1 "${DNS_UPSTREAM[@]}" --dhcp-leasefile="$W/wan.leases" --pid-file="$W/dnsmasq-wan.pid"
}
wan_dnsmasq_start 192.0.2.100 192.0.2.150
nsx wan iperf3 -s -D -B 198.18.0.1 --pidfile "$W/iperf3.pid"

# PPPoE server of the ISP (pppd needs /dev/ppp, passed by docker/run.sh --bench)
PPPOE_OK=0
if [ -c /dev/ppp ] && command -v pppoe-server >/dev/null; then
    mkdir -p /etc/ppp
    printf '"bench" * "bench" *\n' > /etc/ppp/pap-secrets
    printf 'require-pap\nlcp-echo-interval 5\nlcp-echo-failure 3\nms-dns 192.0.2.1\nmtu 1492\nmru 1492\n' \
        > "$W/pppoe-server-options"
    if nsx wan pppoe-server -I eth0 -L 10.64.0.1 -R 10.64.0.10 -N 4 -O "$W/pppoe-server-options" \
            -X "$W/pppoe-server.pid" 2> "$W/pppoe-server.log"; then
        PPPOE_OK=1
    fi
fi

# L2TP LNS of the ISP (pppd needs /dev/ppp, passed by docker/run.sh --bench)
L2TP_OK=0
if [ -c /dev/ppp ] && command -v xl2tpd >/dev/null; then
    mkdir -p /etc/ppp
    printf '"bench" * "bench" *\n' > /etc/ppp/pap-secrets
    printf '"bench" * "bench" *\n' > /etc/ppp/chap-secrets
    cat <<EOF > "$W/xl2tpd-wan.options"
require-pap
refuse-chap
refuse-mschap
refuse-mschap-v2
refuse-eap
lcp-echo-interval 5
lcp-echo-failure 3
ms-dns 192.0.2.1
mtu 1400
mru 1400
EOF
    cat <<EOF > "$W/xl2tpd-wan.conf"
[global]
listen-addr = 192.0.2.1
[lns default]
ip range = 10.65.0.10-10.65.0.20
local ip = 10.65.0.1
require pap = yes
require chap = no
refuse chap = yes
require authentication = yes
pppoptfile = $W/xl2tpd-wan.options
EOF
    : > "$W/xl2tpd-wan.secrets"
    nsx wan xl2tpd -c "$W/xl2tpd-wan.conf" -s "$W/xl2tpd-wan.secrets" \
        -p "$W/xl2tpd-wan.pid" -C "$W/xl2tpd-wan.ctl" -D > "$W/xl2tpd-wan.log" 2>&1 &
    L2TP_PID=$!
    sleep 0.5
    if kill -0 "$L2TP_PID" 2>/dev/null; then
        L2TP_OK=1
    fi
fi

# ---------------------------------------------------------------------------------------------
# The internet (--internet): the wan side forwards through the container to its uplink. A veth
# pair joins them, 198.51.100.0/30 (TEST-NET-2); the wan side routes through the container, the
# container routes the ISP networks back and masquerades what arrives from the wan side. A table
# of its own drops every forwarded packet whose destination is not a public IPv4 address (the
# owner's networks, the container's own address and gateway among them) and forwards no IPv6.
# The filter counts what it drops; the checks read the counters.

INET_FAIL=""
if [ "$INTERNET" = 1 ]; then
    INET_IF="$(ip -4 route show default | sed -n 's/^default .*dev \([^ ]*\).*/\1/p' | head -n 1)"
    INET_GW="$(ip -4 route show default | sed -n 's/^default via \([0-9.]*\).*/\1/p' | head -n 1)"
    case "$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo '?')" in
        1) ;;
        *) INET_FAIL="IPv4 forwarding is off in the container" ;;
    esac
    [ -n "$INET_FAIL" ] || [ -n "$INET_IF" ] || INET_FAIL="the container has no default route"
    [ -n "$INET_FAIL" ] || [ -n "$NFT" ] || INET_FAIL="nft is missing in the container"
    if [ -z "$INET_FAIL" ]; then
        # a crashed earlier run may have left the link or the tables behind
        ip link del v-inet 2>/dev/null || true
        $NFT delete table inet bench_inet_filt 2>/dev/null || true
        $NFT delete table ip bench_inet 2>/dev/null || true
        ip link add v-inet type veth peer name inet0 netns "$(cat "$W/ns-wan.pid")"
        ip addr add 198.51.100.1/30 dev v-inet
        ip link set v-inet up
        nsx wan ip addr add 198.51.100.2/30 dev inet0
        nsx wan ip link set inet0 up
        nsx wan ip route add default via 198.51.100.1
        # the ISP networks the router may use: DHCP on 192.0.2.0/24, PPPoE and L2TP pools
        for net in 192.0.2.0/24 10.64.0.0/24 10.65.0.0/24; do
            ip route add "$net" via 198.51.100.2
        done
        $NFT add table ip bench_inet
        $NFT add chain ip bench_inet post '{ type nat hook postrouting priority srcnat; policy accept; }'
        $NFT add rule ip bench_inet post iifname v-inet oifname "$INET_IF" counter masquerade
        # the filter sees IPv4 and IPv6 (an inet table), so IPv6 can be dropped as a whole
        $NFT add table inet bench_inet_filt
        $NFT add chain inet bench_inet_filt filt '{ type filter hook forward priority 0; policy accept; }'
        $NFT add rule inet bench_inet_filt filt ct state established,related accept
        $NFT add rule inet bench_inet_filt filt meta nfproto ipv6 counter drop
        for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 \
                   169.254.0.0/16 127.0.0.0/8 0.0.0.0/8 224.0.0.0/4 240.0.0.0/4; do
            $NFT add rule inet bench_inet_filt filt ip daddr "$net" counter drop
        done
        # the container's own addresses and its gateway, found at run time
        for addr in "$INET_GW" $(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1); do
            $NFT add rule inet bench_inet_filt filt ip daddr "$addr" counter drop
        done
        log "Internet mode: the wan side routes through $INET_IF (gateway $INET_GW), private destinations are dropped"
    else
        log "Internet mode not available: $INET_FAIL"
    fi
fi

# ---------------------------------------------------------------------------------------------
# The router: MT7628AN = MIPS 24KEc, 64 MiB. The first -nic is malta's onboard card (PCI slot
# 0x0b, IRQ 11) and becomes eth0 (LAN, the default of OpenWrt). The WAN card sits in slot 0x14,
# whose interrupt QEMU's malta routes to IRQ 10, and becomes eth1. In the next free slots it shares
# IRQ 11 with the LAN card (0x12, 0x13) or gets none (0x11); with a shared IRQ the interrupt stops
# arriving for good under iperf3 at the full rate, and both cards go silent (2026-12-09,
# RESEARCH.md, Method and sources).

LAN_MAC=52:54:00:a5:00:01
WAN_MAC=52:54:00:a5:00:02
log "Booting the router (malta, -cpu 24KEc, -m $MEM)..."
qemu-system-mipsel -M malta -cpu 24KEc -m "$MEM" \
    -kernel "$KERNEL" -append "root=/dev/sda rootfstype=squashfs rootwait console=ttyS0" \
    -drive file="$W/rootfs.img",format=raw,if=ide \
    -nic tap,ifname=tap-lan,script=no,downscript=no,model=pcnet,mac=$LAN_MAC \
    -netdev tap,id=wan,ifname=tap-wan,script=no,downscript=no \
    -device pcnet,netdev=wan,mac=$WAN_MAC,addr=0x14 \
    -display none \
    -chardev socket,id=con,path="$W/console.sock",server=on,wait=off,logfile="$W/console.log" \
    -serial chardev:con -monitor unix:"$W/monitor.sock",server=on,wait=off \
    -daemonize -pidfile "$W/qemu.pid"

SSH_OPTS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
          -o BatchMode=yes -o ConnectTimeout=5)
r() { nsx lan ssh "${SSH_OPTS[@]}" root@192.168.1.1 "$@"; }

wait_ssh() {
    local start
    start=$(date +%s)
    until r true 2>/dev/null; do
        if [ $(( $(date +%s) - start )) -gt 300 ]; then
            echo "The router did not answer over SSH within 300 s; last lines of the console:"
            tail -n 30 "$W/console.log"
            exit 1
        fi
        sleep 5
    done
    echo $(( $(date +%s) - start ))
}

# Waits up to $1 seconds for the command to succeed
wait_for() {
    local timeout="$1" start
    shift
    start=$(date +%s)
    # without pipefail: "… | grep -q" would fail when grep stops reading early
    until (set +o pipefail; "$@") >/dev/null 2>&1; do
        [ $(( $(date +%s) - start )) -lt "$timeout" ] || return 1
        sleep 3
    done
}

BOOT_SECS="$(wait_ssh)"
log "SSH up after $BOOT_SECS s"

# The cards must be where the bench expects them
LANDEV="$(r "grep -l -i '$LAN_MAC' /sys/class/net/eth*/address" | cut -d/ -f5)"
WANDEV="$(r "grep -l -i '$WAN_MAC' /sys/class/net/eth*/address" | cut -d/ -f5)"
log "LAN card: $LANDEV, WAN card: $WANDEV"

# malta has no network layout of its own: put the WAN card into the wan interface (and wan6, as
# config_generate does on the router when the kernel has IPv6)
wan_dhcp() {
    r "uci -q get network.wan >/dev/null || uci set network.wan=interface
       uci set network.wan.device='$WANDEV'; uci set network.wan.proto=dhcp
       uci -q delete network.wan.username; uci -q delete network.wan.password
       if [ -d /proc/sys/net/ipv6 ] && ! uci -q get network.wan6 >/dev/null; then
           uci set network.wan6=interface; uci set network.wan6.device='$WANDEV'; uci set network.wan6.proto=dhcpv6
       fi
       uci commit network; /etc/init.d/network reload" >/dev/null
}
wan_up() { r 'ubus call network.interface.wan status' | grep -q '"up": true'; }
wan_dhcp
wait_for 60 wan_up || true


# ---------------------------------------------------------------------------------------------
# Tests

FAILS=0
SKIPS=0
check() {
    local name="$1" out
    shift
    # without pipefail: "… | grep -q" would fail when grep stops reading early, or when the
    # command before it fails although its output matched
    if out="$(set +o pipefail; "$@" 2>&1)"; then
        echo "PASS  $name" | tee -a "$RESULTS"
    else
        echo "FAIL  $name" | tee -a "$RESULTS"
        echo "$out" | tail -n 5 | sed 's/^/      /' | tee -a "$RESULTS"
        FAILS=$((FAILS + 1))
    fi
}
skip() { echo "SKIP  $1: $2" | tee -a "$RESULTS"; SKIPS=$((SKIPS + 1)); }
info() { echo "INFO  $*" | tee -a "$RESULTS"; }
section() { echo "----  $*" | tee -a "$RESULTS"; }
result() { echo "$*" | tee -a "$RESULTS"; }

wan_addr() { r 'ubus call network.interface.wan status' | sed -n 's/.*"address": "\([0-9.]*\)".*/\1/p' | head -n 1; }
has() { r "command -v $1" >/dev/null 2>&1; }

# --- System
t_lan_is_eth0() { [ "$LANDEV" = eth0 ]; }
t_no_unknown_symbols() { ! r dmesg | grep -i 'unknown symbol'; }
t_kernel_clean() { ! r dmesg | grep -E -i 'Oops|BUG:|Kernel panic|Call Trace|segfault'; }
t_uci_defaults_done() { [ -z "$(r 'ls /etc/uci-defaults')" ]; }
t_router_wifi_drivers() { r 'lsmod' | grep -q '^mt7603e' && r 'lsmod' | grep -q '^mt76x2e'; }
# The delay interrupts of both radios by default (mt76 patches 0326 and 0327: delay_int 0x9032880a)
t_mt76_delay_int() { [ "$(r 'cat /sys/module/mt76x02_lib/parameters/delay_int')" = 2419230730 ] &&
    [ "$(r 'cat /sys/module/mt7603e/parameters/delay_int')" = 2419230730 ]; }
# The 5 GHz TX optimization switches by default (mt76 patches 0328-0331: tx_opt 0xf)
t_mt76_tx_opt() { [ "$(r 'cat /sys/module/mt76x02_lib/parameters/tx_opt')" = 15 ]; }
# GRO off on every network device by the kernel of the build (hack patch 601), without any
# configuration, and threaded NAPI on eth0 (/etc/init.d/a5v4-threaded-napi; on malta eth0 comes
# from a module, on the router from a built-in driver); netifd's device status reads the GRO flag
# from the kernel
t_gro_no_config() { ! r 'uci -q show network' | grep -q '\.gro='; }
dev_gro_off() {
    r "ubus call network.device status '{\"name\":\"$1\"}'" | grep -q '"gro": false' || { echo "$1: GRO not off"; return 1; }
}
t_gro_off_eth0() { dev_gro_off eth0; }
t_threaded_napi() {
    [ "$(r 'cat /sys/class/net/eth0/threaded')" = 1 ] || { echo "eth0 threaded: $(r 'cat /sys/class/net/eth0/threaded')"; return 1; }
    r 'grep -l "^napi/eth0-" /proc/[0-9]*/comm' | grep -q . || { echo "no napi/eth0 thread"; return 1; }
}
# Every Wi-Fi interface: the access point (radio0) and the client (radio1) of the bench
t_gro_off_wifi() {
    local devs d
    devs="$(r 'iw dev' | awk '$1 == "Interface" {print $2}')"
    [ -n "$devs" ] || { echo "no Wi-Fi interface"; return 1; }
    for d in $devs; do dev_gro_off "$d" || return 1; done
}
t_gro_off_wg() { dev_gro_off wg0; }
# A device section with gro 1 turns GRO on (set before the reboot at the end, on the WAN card)
t_gro_on_by_section() {
    r "ubus call network.device status '{\"name\":\"$WANDEV\"}'" | grep -q '"gro": true' || { echo "$WANDEV: GRO not on"; return 1; }
}

# --- LAN services
t_lan_dhcp() { nsx lan udhcpc -i eth0 -n -q -f -t 5 -x hostname:benchclient -s /bin/true; }
# The NTP server announced over DHCP (option 42): a client that asks for it (udhcpc -O ntpsrv)
# gets the router's LAN address, which the script of udhcpc sees as $ntpsrv.
t_lan_ntp_dhcp() {
    cat > "$W/udhcpc-ntp.sh" <<EOF
#!/bin/sh
case "\$1" in
    bound|renew) printf '%s\n' "ntpsrv=\${ntpsrv:-}" > "$W/udhcpc-ntp.out" ;;
esac
EOF
    chmod +x "$W/udhcpc-ntp.sh"
    rm -f "$W/udhcpc-ntp.out"
    nsx lan udhcpc -i eth0 -n -q -f -t 5 -O ntpsrv -x hostname:benchclient -s "$W/udhcpc-ntp.sh" || return 1
    grep -qx 'ntpsrv=192.168.1.1' "$W/udhcpc-ntp.out" || { cat "$W/udhcpc-ntp.out" 2>/dev/null; return 1; }
}
t_dns_router_name() { nsx lan dig +short +time=3 +tries=2 "$(r 'uci get system.@system[0].hostname').lan" @192.168.1.1 | grep -qx 192.168.1.1; }
t_dns_dhcp_client() { nsx lan dig +short +time=3 +tries=2 benchclient.lan @192.168.1.1 | grep -q '^192\.168\.1\.'; }
# DNS of the internet: dnsmasq asks the WAN's DNS (with https-dns-proxy in the image, after
# t_doh_off)
t_dns() {
    local a
    a="$(nsx lan dig +short +time=3 +tries=2 host.openwrt-bench.net @192.168.1.1)"
    [ "$a" = 198.18.0.1 ] && return 0
    echo "the router answered: '$a'"
    echo "the ISP's DNS through NAT: '$(nsx lan dig +short +time=3 +tries=1 host.openwrt-bench.net @192.0.2.1)'"
    echo "resolv.conf.auto: $(r 'cat /tmp/resolv.conf.d/resolv.conf.auto' | tr '\n' ' ')"
    r 'logread | grep -i dnsmasq | tail -n 2'
    return 1
}
# One SNTP request (mode 3); a server answers in mode 4 with a transmit time
t_ntp_server() {
    nsx lan python3 -I -c '
import socket, struct, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(5)
s.sendto(b"\x23" + 47 * b"\0", ("192.168.1.1", 123))
data = s.recv(512)
mode, seconds = data[0] & 7, struct.unpack("!I", data[40:44])[0]
print("mode", mode, "transmit", seconds)
sys.exit(0 if mode == 4 and seconds else 1)'
}

# --- Internet (--internet): checks that need the real internet behind the ISP
# Measurements of the internet checks go to a file: check() captures the output of a test and
# discards it on PASS. The section prints the notes as INFO lines after its checks.
inet_note() { printf '%s\n' "$*" >> "$W/inet-notes.txt"; }
inet_doh_hosts() { # the DoH server names of the router's configuration
    r 'uci -q show https-dns-proxy' | sed -n "s/.*resolver_url='https:\/\/\([^\/']*\)\/.*/\1/p" | sort -u
}
inet_cert_dates() { # $1 = host; prints "<notBefore> <notAfter>" as unix seconds
    python3 - "$1" <<'PY'
import socket, ssl, sys
host = sys.argv[1]
ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE
with socket.create_connection((host, 443), 10) as s:
    with ctx.wrap_socket(s, server_hostname=host) as t:
        der = t.getpeercert(True)
from cryptography import x509
c = x509.load_der_x509_certificate(der)
print(int(c.not_valid_before_utc.timestamp()), int(c.not_valid_after_utc.timestamp()))
PY
}
# The 28-day case only means something while a DoH certificate covers that date: with every
# instance failing TLS the dead zone of RESEARCH.md section 14 is measured, not this check.
inet_28d_applies() {
    local hosts h d t28 ok=1 dates=""
    t28=$(( $(date +%s) - 28 * 86400 ))
    hosts="$(inet_doh_hosts)"
    [ -n "$hosts" ] || { INET_28D_WHY="the DoH servers of the router are unknown"; return 1; }
    for h in $hosts; do
        d="$(inet_cert_dates "$h")" || { INET_28D_WHY="cannot read the certificate of $h"; return 1; }
        set -- $d
        info "DoH certificate $h: notBefore $(date -u -d "@$1" '+%F %T') UTC, notAfter $(date -u -d "@$2" '+%F %T') UTC"
        dates="$dates $h $(date -u -d "@$1" '+%F')..$(date -u -d "@$2" '+%F'),"
        if [ "$t28" -ge "$1" ] && [ "$t28" -le "$2" ]; then ok=0; fi
    done
    [ "$ok" = 0 ] && return 0
    INET_28D_WHY="the clock 28 days back ($(date -u -d "@$t28" '+%F %T') UTC) is before every DoH certificate ($(echo $dates | sed 's/,$//'))"
    return 1
}
inet_drops() { # sum of the drop counters of the internet filter
    $NFT list table inet bench_inet_filt 2>/dev/null | sed -n 's/.*counter packets \([0-9]*\).*/\1/p' |
        awk '{s += $1} END {print s+0}'
}
inet_gw() { ip -4 route show default | sed -n 's/^default via \([0-9.]*\).*/\1/p' | head -n 1; }
# a connection that must time out: the packet is dropped, not answered with a reset
inet_blocked() { # $1 = probe from lan|router, $2 = host, $3 = port
    local rc=0
    case "$1" in
        lan) nsx lan curl -sS --max-time 5 -o /dev/null "http://$2:$3/" >/dev/null 2>&1 || rc=$? ;;
        router) r "curl -sS --max-time 5 -o /dev/null 'http://$2:$3/'" >/dev/null 2>&1 || rc=$? ;;
    esac
    [ "$rc" = 28 ] || { echo "$1: http://$2:$3/ gave curl exit $rc, not a timeout"; return 1; }
}
# the control: a SYN from the container itself is answered (open or refused), not dropped
inet_connectable() { # $1 = host, $2 = port
    python3 - "$1" "$2" <<'EOF'
import socket, sys
try:
    socket.create_connection((sys.argv[1], int(sys.argv[2])), 5)
except ConnectionRefusedError:
    pass
except Exception:
    sys.exit(1)
EOF
}
t_inet_router_https() { r 'curl -fsS --max-time 30 -o /dev/null https://1.1.1.1/'; }
# DNS through the router; then TCP and TLS through its NAT to the address it gave
t_inet_lan_https() {
    local ip
    ip="$(nsx lan dig +short +time=5 +tries=2 example.com @192.168.1.1 | grep -E '^[0-9.]+$' | head -n 1)"
    [ -n "$ip" ] || { echo "example.com does not resolve through the router"; return 1; }
    nsx lan curl -fsS --max-time 30 -o /dev/null --resolve "example.com:443:$ip" https://example.com/
}
t_inet_isolation() {
    local gw before after
    gw="$(inet_gw)"
    [ -n "$gw" ] || { echo "no default route in the container"; return 1; }
    before="$(inet_drops)"
    inet_blocked router "$gw" 80 || { echo "the router reached the container's gateway"; return 1; }
    inet_blocked lan "$gw" 80 || { echo "the LAN client reached the container's gateway"; return 1; }
    if [ -n "${BENCH_PRIVATE_PROBE:-}" ]; then
        inet_blocked router "$BENCH_PRIVATE_PROBE" 80 || { echo "the router reached the private probe"; return 1; }
        inet_blocked lan "$BENCH_PRIVATE_PROBE" 80 || { echo "the LAN client reached the private probe"; return 1; }
    else
        inet_note "no BENCH_PRIVATE_PROBE in the environment: the private probe is not tried"
    fi
    after="$(inet_drops)"
    [ "$after" -gt "$before" ] || { echo "the drop counters did not rise ($before -> $after)"; return 1; }
    inet_note "dropped by the internet filter: $before -> $after packets"
    inet_connectable "$gw" 80 || { echo "the container itself cannot reach its gateway $gw"; return 1; }
}
t_inet_doh_names() {
    local n
    for n in example.com openwrt.org wikipedia.org; do
        nsx lan dig +short +time=5 +tries=2 "$n" @192.168.1.1 | grep -qE '^[0-9a-f.:]+$' ||
            { echo "$n does not resolve through the router"; return 1; }
    done
}
t_inet_doh_log() { ! r 'logread -e https-dns-proxy' | grep -iE 'error|failed|invalid'; }
# Look up names nobody looked up before, while tcpdump watches the WAN: a name that leaks past
# the DoH proxy would appear on port 53 in clear.
t_inet_doh_capture() {
    local tag n count
    tag="bench$(date +%s)$$"
    ( nsx wan timeout 25 tcpdump -i eth0 -n -l 'udp port 53' > "$W/inet-dns-capture.txt" 2>/dev/null ) &
    local pid=$!
    sleep 1
    for n in 1 2 3; do
        nsx lan dig +short +time=5 +tries=2 "$tag-$n.example.com" @192.168.1.1 >/dev/null || true
    done
    wait "$pid" || true
    count="$(awk 'NF {n++} END {print n+0}' "$W/inet-dns-capture.txt")"
    inet_note "DNS on the WAN during the lookups: $count packets (tmp/qemu-bench/inet-dns-capture.txt)"
    for n in 1 2 3; do
        grep -qiF "$tag-$n.example.com" "$W/inet-dns-capture.txt" 2>/dev/null &&
            { echo "the name $tag-$n.example.com left the WAN in clear"; return 1; }
    done
    if grep -qiE 'cloudflare-dns\.com|dns\.google' "$W/inet-dns-capture.txt" 2>/dev/null; then
        inet_note "bootstrap queries on the WAN: $(grep -oiE 'cloudflare-dns\.com|dns\.google' "$W/inet-dns-capture.txt" | sort | uniq -c | tr -s ' \n' ' ')"
    else
        inet_note "no bootstrap query on the WAN during the lookups"
    fi
}
inet_set_clock() { # $1 = unix seconds; busybox date takes @seconds, and a date string as fallback
    r "date -u -s '@$1'" >/dev/null 2>&1 ||
        r "date -u -s '$(date -u -d "@$1" '+%Y-%m-%d %H:%M:%S')'" >/dev/null 2>&1
}
# Does the router's dnsmasq get an answer (NXDOMAIN counts) for a name nobody asked before?
# With DoH down it answers SERVFAIL instead. (nslookup always prints its server's "Address:" line,
# so only the NXDOMAIN line tells that the query reached a resolver; example.com answers NODATA,
# a nonexistent .com domain answers NXDOMAIN.)
inet_names_answer() { # $1 = a label that was not used before
    local out
    out="$(r "nslookup nx-$1.com 127.0.0.1" 2>&1)" || true
    case "$out" in *NXDOMAIN*) return 0 ;; esac
    return 1
}
# Emulate a boot with a wrong clock: the clock first, then https-dns-proxy, then sysntpd, as
# procd starts them. Poll for up to 300 s when names resolve again and when the clock is right.
inet_boot_clock_case() { # $1 = the clock to set (unix seconds), $2 = a label
    local label="$2" start t_resolve="" t_clock="" diff now tag
    tag="$(date +%s)$$"
    r '/etc/init.d/sysntpd stop' >/dev/null 2>&1 || true
    r '/etc/init.d/https-dns-proxy stop' >/dev/null 2>&1 || true
    inet_set_clock "$1" || { echo "cannot set the clock"; return 1; }
    # a cached record of the NTP servers would hide the dead DNS (SIGHUP clears dnsmasq's cache)
    r 'killall -HUP dnsmasq' >/dev/null 2>&1 || true
    r '/etc/init.d/https-dns-proxy start' >/dev/null 2>&1
    r '/etc/init.d/sysntpd start' >/dev/null 2>&1
    start=$(date +%s)
    while [ $(( $(date +%s) - start )) -lt 300 ]; do
        if [ -z "$t_resolve" ] && inet_names_answer "$tag"; then
            t_resolve=$(( $(date +%s) - start ))
        fi
        now="$(r 'date +%s' 2>/dev/null || true)"
        if [ -n "$now" ]; then
            diff=$(( now - $(date +%s) ))
            if [ "${diff#-}" -le 2 ]; then
                t_clock=$(( $(date +%s) - start ))
                break
            fi
        fi
        sleep 3
    done
    # The clock can beat the first probe (NTP needs the same resolvers): look once more.
    if [ -n "$t_clock" ] && [ -z "$t_resolve" ] && inet_names_answer "$tag"; then
        t_resolve=$(( $(date +%s) - start ))
    fi
    inet_note "clock $label: names after ${t_resolve:-never} s, the clock right after ${t_clock:-never} s"
    if [ -z "$t_clock" ]; then
        r 'logread | grep -E "https-dns-proxy|ntpd" | tail -n 8' || true
        inet_set_clock "$(date +%s)" || true
        return 1
    fi
    [ -n "$t_resolve" ] || { echo "names do not resolve though the clock recovered"; return 1; }
}
t_inet_ntp() {
    local target start now diff
    r '/etc/init.d/sysntpd stop' >/dev/null 2>&1 || true
    target=$(( $(date +%s) - 3600 ))
    inet_set_clock "$target" || { echo "cannot set the clock"; return 1; }
    r '/etc/init.d/sysntpd start' >/dev/null 2>&1
    start=$(date +%s)
    while [ $(( $(date +%s) - start )) -lt 180 ]; do
        now="$(r 'date +%s' 2>/dev/null || true)"
        if [ -n "$now" ]; then
            diff=$(( now - $(date +%s) ))
            if [ "${diff#-}" -le 2 ]; then
                inet_note "NTP: the clock was right after $(( $(date +%s) - start )) s"
                return 0
            fi
        fi
        sleep 3
    done
    r 'logread -e ntpd | tail -n 5' || true
    inet_set_clock "$(date +%s)" || true
    return 1
}
t_inet_clock_28d() { inet_boot_clock_case $(( $(date +%s) - 28 * 86400 )) "28 days behind"; }
# The real update check against GitHub, with the default repository (no hidden url option).
t_inet_fwupdate() {
    local out repo
    repo="$(r "sed -n \"s/^REPO='\\(.*\\)'$/\\1/p\" /rom/etc/a5v4_release" | head -n 1)"
    # a local build of the task has no GitHub remote: the image names no repository; the shared
    # module has no fallback, a release build gets one from A5V4_REPO. Test against this project.
    [ -n "$repo" ] || repo="Dreyk007/openwrt-archer-a5v4-c50v4"
    r '/etc/init.d/fwupdate stop' >/dev/null 2>&1 || true
    wait_for 120 fwu_idle || true
    r "printf \"RELEASE='v25.12.6-a5v4-r1'\nREPO='$repo'\nCOMMIT='bench'\n\" > /etc/a5v4_release
       uci -q delete fwupdate.settings.url; uci commit fwupdate
       rm -rf /tmp/fwupdate; /etc/init.d/fwupdate start" >/dev/null 2>&1
    out="$(r '/usr/libexec/fwupdate check; echo "rc=$?"; cat /tmp/fwupdate/status.json')" || true
    printf '%s\n' "$out" | python3 -c 'import json, sys
lines = sys.stdin.read().splitlines()
print(lines[0])
status = json.loads("\n".join(lines[1:]))
ok = (status["latest"]["tag"] == sys.argv[1] and sys.argv[1] != "v25.12.6-a5v4-r1"
      and status["update"] is True and status["error"] is None)
print("latest", status["latest"]["tag"], "update", status["update"], "error", status["error"])
sys.exit(0 if ok else 1)' "$INET_FWU_TAG" || { r 'cp /rom/etc/a5v4_release /etc/a5v4_release; rm -rf /tmp/fwupdate; /etc/init.d/fwupdate start' >/dev/null 2>&1; return 1; }
    r 'cp /rom/etc/a5v4_release /etc/a5v4_release; rm -rf /tmp/fwupdate; /etc/init.d/fwupdate start' >/dev/null 2>&1
}
# Without a session LuCI answers with its login form (HTTP 403)
t_luci_page() { nsx lan curl -s --max-time 60 http://192.168.1.1/cgi-bin/luci/ | grep -q 'luci_password'; }
# check() runs each test in a subshell, so every test that needs a session logs in itself
luci_session() {
    nsx lan curl -s --max-time 60 http://192.168.1.1/ubus -d \
        '{"jsonrpc":"2.0","id":1,"method":"call","params":["00000000000000000000000000000000","session","login",{"username":"root","password":""}]}' \
        | sed -n 's/.*"ubus_rpc_session": *"\([0-9a-f]*\)".*/\1/p'
}
t_luci_login() { [ -n "$(luci_session)" ]; }
# The login page in the language the browser asks for
t_luci_ru() {
    nsx lan curl -s --max-time 60 -H 'Accept-Language: ru' http://192.168.1.1/cgi-bin/luci/ \
        | grep -q -e 'lang="ru"' && nsx lan curl -s --max-time 60 -H 'Accept-Language: ru' \
        http://192.168.1.1/cgi-bin/luci/ | grep -q 'Пароль'
}
t_luci_rpc() {
    local session
    session="$(luci_session)"
    nsx lan curl -s --max-time 60 http://192.168.1.1/ubus -d \
        "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"call\",\"params\":[\"$session\",\"system\",\"board\",{}]}" \
        | grep -q '"kernel"'
}

# --- WAN and routing
t_wan_dhcp() { wan_addr | grep -q '^192\.0\.2\.1[0-9][0-9]$'; }
t_fw4_inet() { r 'nft list tables' | grep -q 'table inet fw4'; }
t_nat() { nsx lan ping -c 3 -W 2 198.18.0.1; }
nat_once() { nsx lan ping -c 1 -W 2 198.18.0.1; }
# After a change of the WAN, fw4 needs a moment to move the zone to the new device
t_nat_settled() { wait_for 60 nat_once && t_nat; }
t_router_internet() { r 'ping -c 2 -W 2 198.18.0.1' && r 'nslookup host.openwrt-bench.net 127.0.0.1' | grep -q 198.18.0.1; }
t_wan_closed() {
    local addr port
    addr="$(wan_addr)"
    [ -n "$addr" ] || return 1
    for port in 22 80; do
        if nsx wan timeout 5 bash -c "exec 3<>/dev/tcp/$addr/$port" 2>/dev/null; then
            echo "port $port of the WAN address $addr is open"
            return 1
        fi
    done
}
# The WAN zone of the image drops (first-boot defaults): a closed port gives no answer at all, and
# ping still does (OpenWrt's Allow-Ping rule)
t_wan_stealth() {
    local addr
    addr="$(wan_addr)"
    [ -n "$addr" ] || return 1
    nsx wan ping -c 2 -W 2 "$addr" >/dev/null || { echo "no answer to ping on $addr"; return 1; }
    nsx wan python3 -c '
import socket, sys
addr = sys.argv[1]
try:
    socket.create_connection((addr, 22), timeout=3)
except TimeoutError:
    sys.exit(0)
except Exception as e:
    print("TCP 22 of", addr, "answered:", e)
sys.exit(1)' "$addr"
}
t_offload() { r 'cat /proc/net/nf_conntrack' | grep -q OFFLOAD; }
# fw4 rejects on the WAN zone: a closed TCP port answers with a reset, a closed UDP port with an
# ICMP port unreachable (the reject expression of the inet table)
reject_probe() { # $1 = tcp or udp
    local addr
    addr="$(wan_addr)"
    [ -n "$addr" ] || return 1
    nsx wan python3 -c '
import socket, sys
proto, addr = sys.argv[1], sys.argv[2]
try:
    if proto == "tcp":
        socket.create_connection((addr, 22), timeout=3)
    else:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(3)
        s.connect((addr, 9))
        s.send(b"bench")
        s.recv(1)
except ConnectionRefusedError:
    sys.exit(0)
except Exception as e:
    print(proto, addr, e)
sys.exit(1)' "$1" "$addr"
}
t_reject_tcp() { reject_probe tcp; }
t_reject_udp() { reject_probe udp; }
# The WAN zone of the image drops (first-boot defaults); a rule that rejects two ports from the WAN
# keeps the reject expression of the inet table under test
reject_rule() { # $1 = add or delete
    if [ "$1" = add ]; then
        r "uci set firewall.benchreject=rule; uci set firewall.benchreject.name=bench-reject
           uci set firewall.benchreject.src=wan; uci set firewall.benchreject.proto='tcp udp'
           uci set firewall.benchreject.dest_port='22 9'; uci set firewall.benchreject.target=REJECT
           uci commit firewall; fw4 -q reload" >/dev/null
    else
        r "uci -q delete firewall.benchreject; uci commit firewall; fw4 -q reload" >/dev/null
    fi
}
# The defaults of 99-a5v4-defaults: flow offloading, the NTP server and its DHCP option 42, the
# WAN zone dropping, no IPv6 rules, the markers
t_first_boot_defaults() {
    local fw opt
    fw="$(r 'uci show firewall; uci -q get system.ntp.enable_server; uci -q get a5v4.defaults.applied')"
    echo "$fw" | grep -qxF "firewall.@defaults[0].flow_offloading='1'" || { echo "no flow offloading"; return 1; }
    echo "$fw" | grep -qxF "firewall.@defaults[0].drop_invalid='1'" || { echo "invalid packets not dropped"; return 1; }
    [ "$(r 'uci -q get dropbear.@dropbear[0].Interface')" = lan ] || { echo "SSH not bound to the LAN"; return 1; }
    local rule
    for rule in Allow-DHCP-Renew Allow-Ping Allow-IGMP Allow-IPSec-ESP Allow-ISAKMP; do
        echo "$fw" | grep -q "\.name='$rule'$" || { echo "rule $rule is gone"; return 1; }
    done
    local wan
    wan="$(echo "$fw" | sed -n "s/^firewall\.\([^.]*\)\.name='wan'$/\1/p" | head -n 1)"
    echo "$fw" | grep -qxF "firewall.$wan.input='DROP'" || { echo "WAN input does not drop"; return 1; }
    echo "$fw" | grep -qxF "firewall.$wan.forward='DROP'" || { echo "WAN forward does not drop"; return 1; }
    echo "$fw" | grep -qxF "firewall.@defaults[0].input='DROP'" || { echo "default input does not drop"; return 1; }
    echo "$fw" | grep -qxF "firewall.@defaults[0].forward='DROP'" || { echo "default forward does not drop"; return 1; }
    [ "$(echo "$fw" | tail -n 2 | tr '\n' ' ')" = "1 1 " ] || { echo "NTP server or marker missing"; return 1; }
    opt="$(r 'uci -q get dhcp.lan.dhcp_option')"
    [ "$(echo "$opt" | tr ' ' '\n' | grep -c '^42,')" = 1 ] || { echo "no single DHCP option 42: '$opt'"; return 1; }
    echo "$opt" | tr ' ' '\n' | grep -qx '42,0\.0\.0\.0' || { echo "DHCP option 42 is not 42,0.0.0.0: '$opt'"; return 1; }
    [ "$(r 'uci -q get a5v4.defaults.ntp_dhcp')" = 1 ] || { echo "no ntp_dhcp marker"; return 1; }
}
# Root's SSH key login after a flash that keeps the settings: the dropbear of OpenWrt 25.12.7
# refuses root's key login when /etc/dropbear/authorized_keys or /etc/dropbear can be written by
# the group or others, and a settings archive put together on a PC can bring such modes.
# 99-a5v4-defaults takes these write permissions away on every flash. Root has a blank password
# on the bench, and ssh logs in through its initial "none" request before it ever sends a key: the
# password is locked meanwhile, and logread has to name the key. Without the file nothing changes.
t_key_login() {
    local key="$W/bench-key" out
    [ -f "$key" ] || nsx lan ssh-keygen -q -t ed25519 -N '' -f "$key" || return 1
    r "chmod 775 /etc/dropbear
       cat > /etc/dropbear/authorized_keys
       chmod 666 /etc/dropbear/authorized_keys" < "$key.pub" || return 1
    # The watchdog restores the blank password after 60 s, so that a failed key login does not lock
    # the bench out of the router.
    r "cp -p /etc/shadow /tmp/shadow.bench
       (sleep 60; [ -f /tmp/shadow.bench ] && cp /tmp/shadow.bench /etc/shadow; rm -f /tmp/shadow.bench) \
           </dev/null >/dev/null 2>&1 &
       sed -i 's/^root::/root:!:/' /etc/shadow
       sh /rom/etc/uci-defaults/99-a5v4-defaults" >/dev/null || return 1
    if out="$(nsx lan ssh "${SSH_OPTS[@]}" -o PreferredAuthentications=publickey -o IdentitiesOnly=yes -i "$key" \
        root@192.168.1.1 "ls -ld /etc/dropbear /etc/dropbear/authorized_keys
            logread -e dropbear | grep -c 'Pubkey auth succeeded for .root. with ssh-ed25519 key'
            cp /tmp/shadow.bench /etc/shadow; rm -f /tmp/shadow.bench" 2>&1)"; then
        [ "$(echo "$out" | sed -n 1p | cut -d' ' -f1)" = drwxr-xr-x ] || { echo "bad /etc/dropbear mode: $out"; return 1; }
        [ "$(echo "$out" | sed -n 2p | cut -d' ' -f1)" = -rw-r--r-- ] || { echo "bad authorized_keys mode: $out"; return 1; }
        echo "$out" | sed -n 3p | grep -qE '^[1-9][0-9]*$' || { echo "no pubkey auth in logread: $out"; return 1; }
    else
        echo "$out"
        wait_for 90 r true || true
        return 1
    fi
    # without the file the directory keeps its mode
    r "rm -f /etc/dropbear/authorized_keys; chmod 775 /etc/dropbear
       sh /rom/etc/uci-defaults/99-a5v4-defaults" >/dev/null || return 1
    [ "$(r 'ls -ld /etc/dropbear' | cut -d' ' -f1)" = drwxrwxr-x ] || { echo "/etc/dropbear changed without authorized_keys"; return 1; }
    r '[ ! -e /etc/dropbear/authorized_keys ] && chmod 755 /etc/dropbear' || return 1
}
# IPv6 in the LAN: odhcpd announces the ULA prefix of the router, the LAN client takes an address
# by SLAAC and reaches the router over IPv6
lan_ula() { nsx lan ip -6 addr show scope global | grep -q 'inet6 fd'; }
t_ipv6_lan() {
    wait_for 60 lan_ula || { nsx lan ip -6 addr; return 1; }
    local ula
    ula="$(r 'ip -6 addr show dev br-lan scope global' | sed -n 's/.*inet6 \(fd[0-9a-f:]*\)\/.*/\1/p' | head -n 1)"
    [ -n "$ula" ] || { echo "br-lan has no ULA"; return 1; }
    nsx lan ping -6 -c 2 -W 2 "$ula" > /dev/null
}
# The WAN side asks for IPv6 with odhcp6c (the bench offers none), and fw4 has its IPv6 rules
t_ipv6_wan_fw() {
    r 'pidof odhcp6c' > /dev/null || { echo "no odhcp6c"; return 1; }
    r 'nft list ruleset' | grep -q icmpv6 || { echo "no IPv6 rules in fw4"; return 1; }
}
# DoH: https-dns-proxy runs, dnsmasq asks only its instances (noresolv, as the package sets it),
# LAN clients are not forced onto it
t_doh_setup() {
    local d
    r 'pidof https-dns-proxy' > /dev/null || { echo "https-dns-proxy does not run"; return 1; }
    d="$(r 'uci show dhcp; uci -q get https-dns-proxy.config.force_dns')"
    echo "$d" | grep -q "server=.*'127.0.0.1#5053'" || { echo "dnsmasq does not use the proxy"; return 1; }
    echo "$d" | grep -q "^dhcp\..*\.noresolv='1'" || { echo "dnsmasq also asks the WAN's DNS"; return 1; }
    [ "$(echo "$d" | tail -n 1)" = 0 ] || { echo "force_dns is on"; return 1; }
    # HTTP/2, the default of https-dns-proxy: libcurl must have it, or every request logs an error
    r 'curl -V' | grep -q 'HTTP2' || { echo "libcurl without HTTP/2"; return 1; }
    ! r 'logread' | grep -q "HTTP/2 version failed" || { echo "HTTP/2 errors in the log"; return 1; }
}
# DoH turned off as README describes: dnsmasq asks the WAN's DNS again, and no address of a proxy
# instance is left among its servers (feeds-patches/packages/0001)
dns_inet_once() { nsx lan dig +short +time=2 +tries=1 host.openwrt-bench.net @192.168.1.1 | grep -qx 198.18.0.1; }
t_doh_off() {
    local d
    r '/etc/init.d/https-dns-proxy stop; /etc/init.d/https-dns-proxy disable' > /dev/null 2>&1
    ! r 'pidof https-dns-proxy' > /dev/null || { echo "https-dns-proxy still runs"; return 1; }
    d="$(r 'uci show dhcp')"
    ! echo "$d" | grep -q "^dhcp\..*\.noresolv='1'" || { echo "noresolv still set"; return 1; }
    ! echo "$d" | grep "127\.0\.0\.1#505" || { echo "proxy addresses left in dnsmasq"; return 1; }
    wait_for 30 dns_inet_once || true
}
# The VPN modules load when a tunnel is created, not at boot
mod_loaded() { r "grep -q '^$1 ' /proc/modules"; }
t_wg_mod_absent() { ! mod_loaded wireguard; }
t_wg_mod_loaded() { mod_loaded wireguard; }
t_awg_mod_absent() { ! mod_loaded amneziawg; }
t_awg_mod_loaded() { mod_loaded amneziawg; }
# Two AmneziaWG interfaces of the router with the same obfuscation, through 127.0.0.1
awg_obf_handshake() { r 'awg show awg2 latest-handshakes' | awk '$2 > 0' | grep -q .; }
t_awg_obfuscated() { wait_for 60 awg_obf_handshake; }
# Without IPv6 in the kernel config_generate writes no IPv6 settings
t_no_ipv6_config() { ! r 'uci -q get network.wan6; uci -q get network.globals.ula_prefix; uci -q get network.lan.ip6assign' | grep .; }

# The state of a guest that stops answering on SSH: the program counter from the QEMU monitor (with
# the kernel symbol from System.map of our build) and commands on the serial console, a shell
# after Enter. The console's output also lands in console.log; a --hook can use con as well.
SYSMAP="$(ls build_dir/target-mipsel_24kc_musl/linux-malta_le/linux-*/System.map 2>/dev/null | head -n 1 || true)"
[ "$SOURCE" = official ] && SYSMAP=""
mon() { printf '%s\n' "$1" | socat -t 2 - "UNIX-CONNECT:$W/monitor.sock" 2>/dev/null | tr -d '\r'; }
pc_sym() {
    local pc
    pc="$(mon 'info registers' | sed -n 's/^ *pc=\(0x[0-9a-f]*\).*/\1/p' | head -n 1)"
    if [ -n "$SYSMAP" ] && [ -n "$pc" ]; then
        awk -v pc="$pc" 'BEGIN { p = strtonum(pc) } { a = strtonum("0x" $1); if (a <= p && a > best) { best = a; name = $3 } }
            END { printf "%s %s+0x%x\n", pc, name, p - best }' "$SYSMAP"
    else
        echo "${pc:-no pc}"
    fi
}
con() { # $1 = commands, $2 = seconds to wait for their output
    { printf '\n'; sleep 2; printf '%s\n' "$1"; sleep "$2"; } |
        socat -t 3 - "UNIX-CONNECT:$W/console.sock" 2>/dev/null | tr -d '\r'
}
guest_diag() {
    local i
    {
        echo "# $(date -Is) $1"
        for i in 1 2 3 4 5 6 7 8 9 10; do echo "pc $(pc_sym)"; sleep 1; done
        mon 'info registers'
        echo "# serial console"
        con 'echo ==diag==; cat /proc/loadavg; free; top -b -n1 | head -n 25; cat /proc/net/softnet_stat; cat /proc/interrupts; logread | tail -n 40; dmesg | tail -n 20; echo ==end==' 60
    } > "$W/silent-$1.txt" 2>&1
}

offload_run() { # $1 = name of the check
    r "uci set firewall.@defaults[0].flow_offloading=1; uci commit firewall; fw4 -q reload" >/dev/null
    # a stalled connection would keep iperf3 waiting for many minutes
    nsx lan timeout 30 iperf3 -c 198.18.0.1 -t 10 > "$W/iperf3-$2.log" 2>&1 &
    local pid=$!
    sleep 6
    check "$1" t_offload
    wait "$pid" || true
    info "iperf3 LAN -> internet ($2): $(grep -E 'sender$' "$W/iperf3-$2.log" | awk '{print $7, $8}') (TCG, not the router's speed)"
    if ! r true 2>/dev/null; then
        info "the router does not answer on SSH after the iperf3 load ($2): silent-$2.txt"
        guest_diag "$2"
        if wait_for 120 r true; then info "the router answers again"; else info "the router stays silent for 120 s more"; fi
    fi
}

# --- Firmware updates (luci-app-fwupdate), the shared module of openwrt-ax3200. At idle the
# checker sleeps and has downloaded nothing. A test server on the internet host, set in the
# hidden option url, serves release.json, written by the release script of the workflow, and an
# image: the first 3 MiB of the bench's own malta image. The router plays release r10 of a
# made-up series; r12 (auto) is the latest release, r11 (reset) lies between, r9..r1 are older
# releases offered for rollback.
FWU_SRV="$W/fwu-srv"
FWU_URL=http://198.18.0.1:8080
FWU_TAG=v25.12.7-a5v4-r12
FWU_PREV=v25.12.7-a5v4-r10
FWU_OLD=v25.12.7-a5v4-r8
FWU_IMG="$W/openwrt-malta-le-bench.bin"
FWU_USIGN="$REPO/staging_dir/host/bin/usign"
# Anchored: the shell that runs a command over SSH has the pattern in its own command line
fwu_daemon() { r "pgrep -f '^/bin/sh /usr/libexec/fwupdate-daemon'"; }
fwu_busy() { r "pgrep -f '^/usr/bin/ucode /usr/libexec/fwupdate [cd]'" | grep -q .; }
fwu_idle() { ! fwu_busy; }
fwu_daemon_gone() { ! fwu_daemon; }
# Private and resident memory and page tables of the checker and its child (asleep: sleep)
fwu_daemon_mem() {
    r 'd=$(pgrep -f "^/bin/sh /usr/libexec/fwupdate-daemon" | head -n 1)
       for p in $d $(grep -l "^PPid:[[:space:]]*$d\$" /proc/[0-9]*/status 2>/dev/null | cut -d/ -f3); do
           printf "%s %s/%s kB, page tables %s kB; " "$(cat /proc/$p/comm)" \
               "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmPTE:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
       done'
}
fwu_rpcd_mem() {
    r 'for p in $(pidof rpcd); do
           printf "%s %s/%s kB, page tables %s kB; " "$(cat /proc/$p/comm)" \
               "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmPTE:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
       done'
}
t_fwu_idle() {
    fwu_daemon | grep -q . || { echo "the checker does not run"; return 1; }
    ! r 'ls /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part /tmp/fwupdate/download.json' 2>/dev/null
}
# git refuses a checkout of another owner (the bench runs as root)
bench_git() { GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*' "$@"; }
# The releases carried over by the next release.json: r11 (reset) lies between the installed
# r10 and the latest r12 with its note; r9..r1 are older auto releases offered for rollback.
fwu_prev_fixture() {
    mkdir -p "$FWU_SRV" || return 1
    cat > "$FWU_SRV/prev-release.json" <<EOF
{"tag": "v25.12.7-a5v4-r11", "releases": [
 {"tag": "v25.12.7-a5v4-r11", "date": "2026-12-21T00:00:00Z", "url": "$FWU_URL/r11", "upgrade": "reset",
  "note": {"en": "Bench: the settings cannot be kept.", "ru": "Стенд: настройки не сохраняются."},
  "changes": [{"commit": "0000000000", "subject": "bench: a release that resets"}]},
 {"tag": "v25.12.7-a5v4-r10", "date": "2026-12-20T00:00:00Z", "url": "$FWU_URL/r10", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r9", "date": "2026-12-19T00:00:00Z", "url": "$FWU_URL/r9", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r8", "date": "2026-12-18T00:00:00Z", "url": "$FWU_URL/r8", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r7", "date": "2026-12-17T00:00:00Z", "url": "$FWU_URL/r7", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r6", "date": "2026-12-16T00:00:00Z", "url": "$FWU_URL/r6", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r5", "date": "2026-12-15T00:00:00Z", "url": "$FWU_URL/r5", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r4", "date": "2026-12-14T00:00:00Z", "url": "$FWU_URL/r4", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r3", "date": "2026-12-13T00:00:00Z", "url": "$FWU_URL/r3", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r2", "date": "2026-12-12T00:00:00Z", "url": "$FWU_URL/r2", "upgrade": "auto", "changes": []},
 {"tag": "v25.12.7-a5v4-r1", "date": "2026-12-11T00:00:00Z", "url": "$FWU_URL/r1", "upgrade": "auto", "changes": []}]}
EOF
}
# release.json of <tag> written by the shared release script (--id a5v4): the image at the test
# server, the carried releases of the fixture; arguments: [support-url|-] [updater-package]
# [min-target]
fwu_release() { # <tag> <out> [support-url|-] [updater-package] [min-target]
    local img extra=()
    img="$FWU_SRV/releases/download/$1/$(basename "$FWU_IMG")"
    mkdir -p "$(dirname "$img")"
    [ -f "$FWU_IMG" ] || head -c 3145728 "$ROOTFS_GZ" > "$FWU_IMG"
    cp "$FWU_IMG" "$img" || return 1
    if [ $# -ge 3 ] && [ "$3" != - ]; then extra+=(--support-url "$3"); fi
    if [ $# -ge 4 ] && [ -n "$4" ] && [ "$4" != - ]; then extra+=(--updater "$4"); fi
    if [ $# -ge 5 ] && [ -n "$5" ]; then extra+=(--min-target "$5"); fi
    bench_git python3 .github/scripts/fwupdate-release-json.py --id a5v4 --tag "$1" \
        --commit "$(bench_git git rev-parse HEAD)" --repo-url "$FWU_URL" --image "$img" \
        --prev-tag HEAD~2 --prev-json "$FWU_SRV/prev-release.json" \
        --date "2026-12-23T12:00:00Z" "${extra[@]}" > "$2"
}
# release.json of an older release served at its own path for a rollback; optional size (bytes)
# for the memory test
fwu_target_release() { # <tag> [size]
    local tag="$1" dir img
    dir="$FWU_SRV/releases/download/$tag"
    img="$dir/$(basename "$FWU_IMG")"
    mkdir -p "$dir" || return 1
    [ -f "$FWU_IMG" ] || head -c 3145728 "$ROOTFS_GZ" > "$FWU_IMG"
    cp "$FWU_IMG" "$img" || return 1
    bench_git python3 .github/scripts/fwupdate-release-json.py --id a5v4 --tag "$tag" \
        --commit "$(bench_git git rev-parse HEAD)" --repo-url "$FWU_URL" --image "$img" \
        --prev-tag HEAD --prev-json "" --date "2026-12-19T12:00:00Z" > "$dir/release.json" || return 1
    if [ -n "${2:-}" ]; then
        python3 - "$dir/release.json" "$2" <<'PY' || return 1
import json, sys
p, size = sys.argv[1], int(sys.argv[2])
with open(p) as f:
    d = json.load(f)
d['sysupgrade']['size'] = size
with open(p, 'w') as f:
    json.dump(d, f, ensure_ascii=False, indent=1)
PY
    fi
}
# http.server asks the DNS for the name of the address it binds before it listens
# (socket.getfqdn() in HTTPServer.server_bind): in the WAN namespace with a default route that
# can take 20 s, as long as fwu_serve() waits for the server. This one sets the name without
# the lookup.
fwu_serve() {
    [ -f "$W/fwu-http.py" ] || cat > "$W/fwu-http.py" <<'EOF'
import functools, http.server, socketserver, sys
directory, address, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name = address
        self.server_port = port
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
with Server((address, port), handler) as httpd:
    httpd.serve_forever()
EOF
    nsx wan python3 "$W/fwu-http.py" "$FWU_SRV" 198.18.0.1 8080 >> "$W/fwu-srv.log" 2>&1 &
    echo $! > "$W/fwu-srv.pid"
    fwu_up() { r "curl -fsS -o /dev/null $FWU_URL/release.json"; }
    wait_for 20 fwu_up
}
fwu_stop() {
    [ -f "$W/fwu-srv.pid" ] && kill "$(cat "$W/fwu-srv.pid")" 2>/dev/null || true
    rm -f "$W/fwu-srv.pid"
}
# the router plays the earlier release FWU_PREV and reads the test server
fwu_play_prev() {
    r "printf \"RELEASE='$FWU_PREV'\nREPO=''\nCOMMIT='bench'\n\" > /etc/a5v4_release
       uci set fwupdate.settings.url='$FWU_URL/release.json'; uci commit fwupdate
       rm -rf /tmp/fwupdate" >/dev/null
}
# release.json changed on the server: check again, then download
fwu_download() { r '/usr/libexec/fwupdate check >/dev/null 2>&1; /usr/libexec/fwupdate download; echo "rc=$?"; cat /tmp/fwupdate/download.json'; }
fwu_meminfo() { r "grep -E '^(MemFree|MemAvailable|Cached|Shmem):' /proc/meminfo" | tr -s ' \n' ' '; }
fwu_json() { # $1 = file on the router, $2 = a Python expression of s that must hold
    r "cat $1" | python3 -c 'import json, sys
s = json.load(sys.stdin)
if not eval("(" + sys.argv[1] + ")"):
    print(json.dumps(s)[:600])
    sys.exit(1)' "$2"
}
fwu_call() { # <method> [json args]: a method of the updater code, as the page calls it
    local args="${2:-}"
    [ -n "$args" ] || args='{}'
    r "ubus call luci.fwupdate call '{\"method\":\"$1\",\"args\":$args}'"
}
fwu_srv_count() { # <fixed substring of the request line>: requests in the release server log
    [ -f "$W/fwu-srv.log" ] || { echo 0; return 0; }
    grep -c "GET .*$1" "$W/fwu-srv.log" || true
}
fwu_stub_platform() { r 'echo "platform_check_image() { return 0; }" > /lib/upgrade/zz-bench.sh'; }
fwu_unstub_platform() { r 'rm -f /lib/upgrade/zz-bench.sh'; }

# --- Static checks of the installed files: the menu, the page title and the packages code
t_fwu_menu_alias() {
    r 'cat /usr/share/luci/menu.d/luci-app-fwupdate.json' | python3 -c 'import json, sys
m = json.load(sys.stdin)
assert set(m) == {"admin/a5v4", "admin/a5v4/fwupdate", "admin/system/fwupdate"}, sorted(m)
top, fw, al = m["admin/a5v4"], m["admin/a5v4/fwupdate"], m["admin/system/fwupdate"]
assert top.get("title") == "Archer A5 / C50 v4" and top.get("order") == 30, top
assert top.get("action", {}).get("type") == "firstchild" and top["action"].get("recurse") is True, top
assert fw.get("title") == "Build updates" and fw.get("order") == 20, fw
assert fw.get("action") == {"type": "view", "path": "system/fwupdate"}, fw
assert (fw.get("depends") or {}).get("acl") == ["luci-app-fwupdate"], fw
assert al.get("action") == {"type": "alias", "path": "admin/a5v4/fwupdate"}, al' || return 1
    ! r '[ -e /usr/share/luci/menu.d/luci-app-fwupdate.system.json ]'
}
t_fwu_page_title() {
    local name
    name="$(r 'cat /usr/share/fwupdate/build.json' | python3 -c 'import json, sys; print(json.load(sys.stdin).get("name", ""))')" || return 1
    [ "$name" = "Archer A5 v4 / C50 v4" ] || { echo "build name: $name"; return 1; }
    r "test -f /www/luci-static/resources/view/system/fwupdate.js &&
       grep -q '%s build updates' /www/luci-static/resources/fwupdate/page.js &&
       grep -q 'Build updates' /usr/share/luci/menu.d/luci-app-fwupdate.json &&
       grep -q 'Обновления сборки %s' /usr/lib/lua/luci/i18n/fwupdate.ru.lmo &&
       grep -q 'Обновления сборки' /usr/lib/lua/luci/i18n/fwupdate.ru.lmo"
}
t_fwu_no_packages() {
    r 'test ! -e /usr/libexec/fwupdate-packages &&
       test ! -e /usr/share/ucode/fwupdate/packages.uc &&
       test ! -e /usr/share/ucode/fwupdate/cli_packages.uc &&
       test ! -e /usr/share/fwupdate/cmd/fwupdate-packages.uc &&
       test ! -e /www/luci-static/resources/fwupdate/packages.js &&
       test ! -e /lib/upgrade/keep.d/luci-app-fwupdate &&
       test -z "$(grep -l "BEGIN PACKAGES" /www/luci-static/resources/fwupdate/common.js /www/luci-static/resources/fwupdate/page.js /www/luci-static/resources/fwupdate/notice.js 2>/dev/null)"' || return 1
    fwu_json /usr/share/fwupdate/build.json 's["features"]["packages"] is False' || return 1
    r "ubus call luci.fwupdate status" | python3 -c 'import json, sys
d = json.load(sys.stdin)
assert d["build"]["features"]["packages"] is False, d' || return 1
    r "ubus call luci.fwupdate packages" | grep -Eq '"error"[[:space:]]*:[[:space:]]*"disabled"'
}

# The status lists both newer releases with their changes, newest first, and the method of the
# update is the strictest of them (reset)
t_fwu_check() {
    r "uci set fwupdate.settings.url='$FWU_URL/release.json'; uci commit fwupdate
       /usr/libexec/fwupdate check" || return 1
    fwu_json /tmp/fwupdate/status.json \
        's["update"] is True and s["local"] is False and s["method"] == "reset" and s["error"] is None
         and [x["tag"] for x in s["releases"]] == ["'"$FWU_TAG"'", "v25.12.7-a5v4-r11"]
         and len(s["releases"][0]["changes"]) == 2 and s["releases"][0]["upgrade"] == "auto"
         and s["releases"][1]["upgrade"] == "reset" and s["releases"][1]["note"]["ru"]
         and s["latest"]["sysupgrade"]["size"] > 1000000'
}
# The update status as the Overview notice asks it (common.callStatus via the LuCI session, ACL)
t_fwu_notice() {
    local session out
    session="$(luci_session)"
    out="$(nsx lan curl -s --max-time 60 http://192.168.1.1/ubus -d \
        "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"call\",\"params\":[\"$session\",\"luci.fwupdate\",\"status\",{}]}")" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys
d = json.load(sys.stdin)
r = d.get("result") or []
s = r[1] if len(r) > 1 and isinstance(r[1], dict) else {}
st = s.get("status") or {}
ok = (s.get("off") is False and st.get("update") is True
      and (st.get("latest") or {}).get("tag") == sys.argv[1]
      and (s.get("settings") or {}).get("notify") is True)
if not ok:
    print(json.dumps(d)[:400])
sys.exit(0 if ok else 1)' "$FWU_TAG"
}
# The support link: the build's (CONFIG_FWUPDATE_SUPPORT_URL of the seed, in build.json) while
# release.json names none; a valid one of release.json replaces it, "" hides the line, and any
# other value (http, javascript:) is dropped, so the build's shows again
FWU_SUPPORT="$(sed -n 's/^CONFIG_FWUPDATE_SUPPORT_URL="\(.*\)"$/\1/p' a5v4.config)"
fwu_rpc_status() { r 'ubus call luci.fwupdate status'; }
fwu_support_is() { # <want>: status rpc answers support == <want>
    fwu_rpc_status | python3 -c 'import json, sys
d = json.load(sys.stdin)
if d.get("support") != sys.argv[1]:
    print("support: %r" % d.get("support"))
    sys.exit(1)' "$1"
}
fwu_support_restore() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    r '/usr/libexec/fwupdate check' || return 1
}
t_fwu_support_build() {
    case "$FWU_SUPPORT" in https://*) ;; *) echo "no CONFIG_FWUPDATE_SUPPORT_URL in a5v4.config"; return 1 ;; esac
    fwu_json /usr/share/fwupdate/build.json 's["support"] == "'"$FWU_SUPPORT"'"' &&
        fwu_json /tmp/fwupdate/status.json '"support" not in s' && fwu_support_is "$FWU_SUPPORT"
}
t_fwu_support_link() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" https://example.org/support/ || return 1
    r '/usr/libexec/fwupdate check' || return 1
    fwu_json /tmp/fwupdate/status.json "s.get('support') == 'https://example.org/support/'" &&
        fwu_support_is https://example.org/support/ || { fwu_support_restore || true; return 1; }
    fwu_support_restore
}
t_fwu_support_empty() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" "" || return 1
    r '/usr/libexec/fwupdate check' || return 1
    fwu_json /tmp/fwupdate/status.json "s.get('support') == ''" &&
        fwu_support_is "" || { fwu_support_restore || true; return 1; }
    fwu_support_restore
}
t_fwu_support_dropped() {
    local url rc=0
    for url in 'http://example.org/support/' 'javascript:alert(1)'; do
        fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || { rc=1; break; }
        python3 - "$FWU_SRV/release.json" "$url" <<'PY' || { rc=1; break; }
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
d['support'] = {'url': sys.argv[2]}
with open(sys.argv[1], 'w') as f:
    json.dump(d, f)
PY
        if ! r '/usr/libexec/fwupdate check' || ! fwu_json /tmp/fwupdate/status.json '"support" not in s' ||
           ! fwu_support_is "$FWU_SUPPORT"; then
            echo "kept $url"
            rc=1
            break
        fi
    done
    fwu_support_restore || rc=1
    return $rc
}
# The line and its Russian translation are in the common code and fwupdate.ru.lmo
t_fwu_support_page() {
    r "grep -q 'Support the project' /www/luci-static/resources/fwupdate/common.js &&
       grep -q 'Поддержать проект' /usr/lib/lua/luci/i18n/fwupdate.ru.lmo &&
       grep -q 'Нравится сборка?' /usr/lib/lua/luci/i18n/fwupdate.ru.lmo"
}

# --- The rollback list of the status: release.json's rollback_min, else build.json's
# (CONFIG_FWUPDATE_ROLLBACK_MIN = v25.12.7-a5v4-r1); an unknown value is ignored
t_fwu_rb_list_with() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" - - v25.12.7-a5v4-r6 || return 1
    r '/usr/libexec/fwupdate check' || return 1
    fwu_json /tmp/fwupdate/status.json \
        "[x['tag'] for x in s['rollback']['releases']] == ['v25.12.7-a5v4-r9', 'v25.12.7-a5v4-r8', 'v25.12.7-a5v4-r7', 'v25.12.7-a5v4-r6']"
}
t_fwu_rb_list_without() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    r '/usr/libexec/fwupdate check' || return 1
    fwu_json /tmp/fwupdate/status.json \
        "[x['tag'] for x in s['rollback']['releases']] == ['v25.12.7-a5v4-r9', 'v25.12.7-a5v4-r8', 'v25.12.7-a5v4-r7', 'v25.12.7-a5v4-r6', 'v25.12.7-a5v4-r5', 'v25.12.7-a5v4-r4', 'v25.12.7-a5v4-r3', 'v25.12.7-a5v4-r2', 'v25.12.7-a5v4-r1']"
}
t_fwu_rb_list_foreign() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    python3 - "$FWU_SRV/release.json" <<'PY' || return 1
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
d['rollback_min'] = 'v25.12.7-ax3200-r5'
with open(sys.argv[1], 'w') as f:
    json.dump(d, f, ensure_ascii=False, indent=1)
PY
    r '/usr/libexec/fwupdate check' || return 1
    fwu_json /tmp/fwupdate/status.json \
        "[x['tag'] for x in s['rollback']['releases']] == ['v25.12.7-a5v4-r9', 'v25.12.7-a5v4-r8', 'v25.12.7-a5v4-r7', 'v25.12.7-a5v4-r6', 'v25.12.7-a5v4-r5', 'v25.12.7-a5v4-r4', 'v25.12.7-a5v4-r3', 'v25.12.7-a5v4-r2', 'v25.12.7-a5v4-r1']"
}

# --- Download: size and SHA256, progress, cancel, reuse, errors
# Size and SHA256 match; then sysupgrade of malta refuses the image (no platform_check_image)
t_fwu_download_malta() {
    fwu_download | grep -q '^rc=1' || return 1
    fwu_json /tmp/fwupdate/download.json 's["error"] == "invalid" and "not implemented" in s.get("detail", "")' &&
        ! r 'ls /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part' 2>/dev/null
}
# With a platform check that accepts it, the image is ready to install; the memory test filled
# dl.mem (MemAvailable, not df); discard frees the image
t_fwu_download_ready() {
    local sum
    fwu_stub_platform || return 1
    fwu_meminfo > "$W/fwu-mem.txt"
    fwu_download | grep -q '^rc=0' || { fwu_unstub_platform; return 1; }
    sum="$(sha256sum < "$FWU_IMG" | cut -d' ' -f1)"
    fwu_json /tmp/fwupdate/download.json \
        's["state"] == "ready" and s["valid"] is True and s["allow_backup"] is True and s["sha256"] == "'"$sum"'"
         and "before_drop" in s["mem"] and "waited" in s["mem"]
         and s["mem"]["available"] >= s["mem"]["needed"]' || { fwu_unstub_platform; return 1; }
    [ "$(r 'sha256sum /tmp/fwupdate/firmware.bin' | cut -d' ' -f1)" = "$sum" ] || { fwu_unstub_platform; return 1; }
    echo "; with the image in /tmp: $(fwu_meminfo)" >> "$W/fwu-mem.txt"
    r 'ubus call luci.fwupdate discard' | grep -q '"ok"' && ! r 'ls /tmp/fwupdate/firmware.bin' 2>/dev/null || { fwu_unstub_platform; return 1; }
    fwu_unstub_platform
}
# The progress the page shows while a download runs: what luci.fwupdate status (the rpcd plugin
# the page polls) answers while a watcher on the router samples it; the rates are slowed so the
# samples see downloading, verifying and ready
t_fwu_progress() {
    fwu_stub_platform || return 1
    r 'rm -f /tmp/fwupdate/download.json /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part /tmp/fwu-watch.log;
       echo "limit-rate = 2M" > /root/.curlrc' || { fwu_unstub_platform; return 1; }
    r 'cat > /tmp/fwu-watch.uc' <<'EOS' || { fwu_unstub_platform; return 1; }
import { writefile } from 'fs';
const methods = loadfile('/usr/share/rpcd/ucode/fwupdate.uc')()['luci.fwupdate'];
let last = '', out = '';
const put = () => writefile('/tmp/fwu-watch.log', out);
for (let i = 0; i < 1500; i++) {
    let d = null;
    try { d = methods.status.call({ args: {} }).download; } catch (e) { }
    if (d) {
        const line = sprintf('%s %d %d %d %d', d.state || '?', d.verifying ? 1 : 0, d.checking ? 1 : 0, d.done || 0, d.size || 0);
        if (line != last) {
            out += line + '\n';
            last = line;
            put();
        }
        if (d.state == 'ready' || d.state == 'error')
            break;
    }
    sleep(30);
}
EOS
    r '(ucode /tmp/fwu-watch.uc) </dev/null >/dev/null 2>&1 &' || true
    sleep 1
    r '/usr/libexec/fwupdate download' || { r 'rm -f /root/.curlrc'; fwu_unstub_platform; return 1; }
    r 'rm -f /root/.curlrc'
    sleep 1
    r 'cat /tmp/fwu-watch.log' > "$W/fwu-progress.txt" || { fwu_unstub_platform; return 1; }
    python3 - "$W/fwu-progress.txt" <<'EOS'
import sys
rows = [l.split() for l in open(sys.argv[1]) if l.strip()]
names = []
for s, ver, chk, _, _ in rows:
    names.append(s + ('(check)' if chk == '1' else '(verifying)' if ver == '1' else ''))
print('states:', ' '.join(names))
assert rows and rows[-1][0:3] == ['ready', '0', '0'], 'the last sample is not ready'
assert not any(s == 'verifying' for s, _, _, _, _ in rows), 'state verifying must stay downloading'
assert any(s == 'downloading' and ver == '1' and chk == '0' for s, ver, chk, _, _ in rows), 'no verifying flag seen'
prog = [(s, int(ver), int(done), int(size)) for s, ver, chk, done, size in rows if chk == '0']
assert len(prog) >= 2, 'too few progress samples'
pct, verified, dl_dones = 0, False, []
for s, ver, done, size in prog:
    if s == 'downloading' and ver == 0:
        assert size > 0 and 0 <= done <= size, 'downloading at %d of %d' % (done, size)
        dl_dones.append(done)
        shown = done * 100 // size
    elif s == 'downloading' and ver == 1:
        assert size > 0 and done in (0, size), 'verifying at %d of %d' % (done, size)
        verified = True
        shown = 100
    elif s == 'ready':
        assert ver == 0 and size > 0 and done == size, 'ready at %d of %d' % (done, size)
        shown = 100
    else:
        raise AssertionError('unexpected state %s' % s)
    shown = max(0, min(100, shown))
    assert shown >= pct, 'the page percent went back: %d -> %d' % (pct, shown)
    pct = shown
assert verified, 'no verifying flag in the progress samples'
assert pct == 100, 'the page did not reach 100 %'
assert dl_dones == sorted(dl_dones), 'downloaded bytes went back: %r' % dl_dones
EOS
    local rc=$?
    fwu_unstub_platform
    return "$rc"
}
fwu_download_ready_wait() { # up to 60 s for download.json ready
    local i
    for i in $(seq 1 60); do
        r 'grep -Eq "\"state\"[[:space:]]*:[[:space:]]*\"ready\"" /tmp/fwupdate/download.json' && return 0
        sleep 1
    done
    echo "download.json: $(r 'cat /tmp/fwupdate/download.json')"
    return 1
}
# The page's download: started, busy, cancelled (nothing left), started again to the end, and a
# second start reuses the verified image without another request
t_fwu_start_cancel() {
    local out i i0 seen=0 k
    fwu_stub_platform || return 1
    r 'rm -f /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part /tmp/fwupdate/download.json; echo "limit-rate = 1M" > /root/.curlrc' || { fwu_unstub_platform; return 1; }
    out="$(r "ubus call luci.fwupdate call '{\"method\":\"download_start\",\"args\":{}}'" | tr -d '\n\t')"
    for k in $(seq 1 100); do
        if r 'test -s /tmp/fwupdate/firmware.part' 2>/dev/null; then seen=1; break; fi
        sleep 0.1
    done
    [ "$seen" = 1 ] && out="$out part=1"
    out="$out$(r "ubus call luci.fwupdate call '{\"method\":\"download_start\",\"args\":{}}'" | tr -d '\n\t')"
    out="$out$(r "ubus call luci.fwupdate call '{\"method\":\"download_cancel\",\"args\":{}}'" | tr -d '\n\t')"
    r 'rm -f /root/.curlrc'
    printf '%s\n' "$out" > "$W/fwu-start-cancel.txt"
    printf '%s' "$out" | tr -d ' \n' | grep -qF '{"result":"started"}part=1{"result":"busy","rollback":false}{"result":"ok"}' ||
        { cat "$W/fwu-start-cancel.txt"; fwu_unstub_platform; return 1; }
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'error' and s['error'] == 'cancelled' and s['tag'] == '$FWU_TAG'" || { fwu_unstub_platform; return 1; }
    r 'ls /tmp/fwupdate/firmware.* /tmp/fwupdate/download.pid /tmp/fwupdate/download.cancel 2>/dev/null; pgrep -f "[f]wupdate download"; pgrep -f "[f]wupdate.uc download"; true' > "$W/fwu-cancel-left.txt"
    [ ! -s "$W/fwu-cancel-left.txt" ] || { echo "left after the cancel: $(cat "$W/fwu-cancel-left.txt")"; fwu_unstub_platform; return 1; }
    ! r "logread | grep -q 'failed in download'" || { echo "the cancel counted as a crash"; fwu_unstub_platform; return 1; }

    fwu_call download_start | grep -q started || { fwu_unstub_platform; return 1; }
    fwu_download_ready_wait || { fwu_unstub_platform; return 1; }
    i0="$(fwu_srv_count '/releases/download/')"
    fwu_call download_start | grep -q started || { fwu_unstub_platform; return 1; }
    fwu_download_ready_wait || { fwu_unstub_platform; return 1; }
    i="$(fwu_srv_count '/releases/download/')"
    [ "$i" -eq "$i0" ] || { echo "image requests: $i0 -> $i, expected none"; fwu_unstub_platform; return 1; }
    fwu_call download_cancel | grep -q ok || { fwu_unstub_platform; return 1; }
    r 'test -s /tmp/fwupdate/firmware.bin && ! test -e /tmp/fwupdate/download.pid' ||
        { echo "a cancel after the end removed the image, or the pid file stayed"; fwu_unstub_platform; return 1; }
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'ready' and 'reuse' not in s and 'checking' not in s" || { fwu_unstub_platform; return 1; }
    fwu_unstub_platform
}
t_fwu_bad_checksum() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    sed -i 's/"sha256": "[0-9a-f]*"/"sha256": "'"$(printf '%064d' 0)"'"/' "$FWU_SRV/release.json"
    fwu_download | grep -q '^rc=1' || return 1
    fwu_json /tmp/fwupdate/download.json 's["error"] == "checksum"' &&
        ! r 'ls /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part' 2>/dev/null
}
# An image larger than MemAvailable minus the margin is not downloaded at all, also after the drop
# of the page cache, and without waiting for memory that the drop cannot free
t_fwu_no_memory() {
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    sed -i 's/"size": [0-9]*/"size": 67108864/' "$FWU_SRV/release.json"
    : > "$W/fwu-srv.log"
    fwu_download | grep -q '^rc=1' || return 1
    fwu_json /tmp/fwupdate/download.json 's["error"] == "space" and s["mem"]["available"] < s["mem"]["needed"]
        and "before_drop" in s["mem"] and s["mem"]["waited"] == 0' &&
        ! grep -q 'GET /releases/' "$W/fwu-srv.log"
}
# MemAvailable is short by delta KiB after the page cache is dropped, but the drop freed at least
# that much: room_for waits for the freed pages. Cancel during that wait (download): it ends as
# cancelled at once and nothing writes download.json afterwards. Prints the needed KiB.
fwu_mem_wait_size() { # <delta KiB>: image size in bytes that makes needed = MemAvailable + delta
    local m
    m="$(r 'grep -E "^(MemAvailable|Cached|Shmem):" /proc/meminfo')" || return 1
    printf '%s\n' "$m" | python3 -c 'import sys
d = {}
for l in sys.stdin:
    k, v = l.split(":")
    d[k] = int(v.split()[0])
delta = int(sys.argv[1])
needed = d["MemAvailable"] + delta
size = max(1024, (needed - 6144) * 1024)
print(size)' "$1"
}
t_fwu_memcancel_update() {
    local delta=512 size before after1 after2
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    size="$(fwu_mem_wait_size "$delta")" || return 1
    sed -i 's/"size": [0-9]*/"size": '"$size"'/' "$FWU_SRV/release.json"
    r 'rm -f /tmp/fwupdate/download.json /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part' || return 1
    r '/usr/libexec/fwupdate check' >/dev/null 2>&1 || return 1
    : > "$W/fwu-srv.log"
    r "ubus call luci.fwupdate call '{\"method\":\"download_start\",\"args\":{}}'" >/dev/null || return 1
    # wait until room_for has dropped the page cache and waits (mem without available, no part)
    local i=0 inwait=0
    while [ "$i" -lt 100 ]; do
        if r 'grep -q "\"before_drop\"" /tmp/fwupdate/download.json 2>/dev/null && ! grep -q "\"available\"" /tmp/fwupdate/download.json && ! grep -q "\"error\"" /tmp/fwupdate/download.json'; then
            inwait=1
            break
        fi
        sleep 0.1
        i=$((i + 1))
    done
    [ "$inwait" = 1 ] || { echo "no memory wait seen: $(r 'cat /tmp/fwupdate/download.json')"; return 1; }
    sleep 0.5
    r "ubus call luci.fwupdate call '{\"method\":\"download_cancel\",\"args\":{}}'" | grep -Eq '"result"[[:space:]]*:[[:space:]]*"ok"' || return 1
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'error' and s['error'] == 'cancelled'" || return 1
    after1="$(r 'cat /tmp/fwupdate/download.json; stat -c %Y /tmp/fwupdate/download.json')"
    sleep 5
    after2="$(r 'cat /tmp/fwupdate/download.json; stat -c %Y /tmp/fwupdate/download.json')"
    [ "$after1" = "$after2" ] || { echo "download.json changed after the cancel: $after1 -> $after2"; return 1; }
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'error' and s['error'] == 'cancelled' and 'available' not in s.get('mem', {})" || return 1
    r 'test ! -e /tmp/fwupdate/firmware.part && test ! -e /tmp/fwupdate/firmware.bin && test ! -e /tmp/fwupdate/download.pid && test ! -e /tmp/fwupdate/download.cancel' || return 1
    ! r 'pgrep -f "[f]wupdate download" >/dev/null 2>&1' || { echo "the download process is still running"; return 1; }
    ! grep -q 'GET /releases/' "$W/fwu-srv.log" || { echo "the image was requested although the memory test was waiting"; return 1; }
}
# The memory test of a rollback and its cancel during the wait
t_fwu_memcancel_rollback() {
    local size out i=0 inwait=0 after1 after2
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    fwu_target_release "$FWU_OLD" || return 1
    r '/usr/libexec/fwupdate check' >/dev/null 2>&1 || return 1
    size="$(fwu_mem_wait_size 512)" || return 1
    fwu_target_release "$FWU_OLD" "$size" || return 1
    r 'rm -f /tmp/fwupdate/download.json /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part' || return 1
    out="$(fwu_call rollback_start '{"tag":"'"$FWU_OLD"'"}')" || return 1
    printf '%s' "$out" | grep -Eq '"result"[[:space:]]*:[[:space:]]*"started"' || { echo "rollback_start: $out"; return 1; }
    while [ "$i" -lt 100 ]; do
        if r 'grep -q "\"before_drop\"" /tmp/fwupdate/download.json 2>/dev/null && ! grep -q "\"available\"" /tmp/fwupdate/download.json && ! grep -q "\"error\"" /tmp/fwupdate/download.json'; then
            inwait=1
            break
        fi
        sleep 0.1
        i=$((i + 1))
    done
    [ "$inwait" = 1 ] || { echo "no rollback memory wait seen: $(r 'cat /tmp/fwupdate/download.json')"; return 1; }
    sleep 0.5
    r "ubus call luci.fwupdate call '{\"method\":\"rollback_cancel\",\"args\":{}}'" | grep -Eq '"result"[[:space:]]*:[[:space:]]*"ok"' || return 1
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'error' and s['error'] == 'cancelled' and s.get('rollback') is True" || return 1
    after1="$(r 'cat /tmp/fwupdate/download.json; stat -c %Y /tmp/fwupdate/download.json')"
    sleep 5
    after2="$(r 'cat /tmp/fwupdate/download.json; stat -c %Y /tmp/fwupdate/download.json')"
    [ "$after1" = "$after2" ] || { echo "download.json changed after the rollback cancel: $after1 -> $after2"; return 1; }
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'error' and s['error'] == 'cancelled' and s.get('rollback') is True and 'available' not in s.get('mem', {})" || return 1
    r 'test ! -e /tmp/fwupdate/firmware.part && test ! -e /tmp/fwupdate/firmware.bin && test ! -e /tmp/fwupdate/rollback.pid && test ! -e /tmp/fwupdate/rollback.cancel' || return 1
    ! r 'pgrep -f "cmd/fwupdate.uc rollback" >/dev/null 2>&1' || { echo "the rollback download process is still running"; return 1; }
    fwu_target_release "$FWU_OLD" || return 1
    r 'rm -f /tmp/fwupdate/download.json' || return 1
}
# A rollback download to ready (memory test filled dl.mem), then the install call reaches
# sysupgrade with the verified image; sysupgrade is stubbed, so nothing is written to a flash
t_fwu_rb_ready_install() {
    local sum out i
    fwu_stub_platform || return 1
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    fwu_target_release "$FWU_OLD" || return 1
    r '/usr/libexec/fwupdate check' >/dev/null 2>&1 || return 1
    r 'rm -f /tmp/fwupdate/download.json /tmp/fwupdate/firmware.bin /tmp/fwupdate/firmware.part' || return 1
    out="$(fwu_call rollback_start '{"tag":"'"$FWU_OLD"'"}')" || return 1
    printf '%s' "$out" | grep -Eq '"result"[[:space:]]*:[[:space:]]*"started"' || { echo "rollback_start: $out"; fwu_unstub_platform; return 1; }
    for i in $(seq 1 120); do
        r 'test -f /tmp/fwupdate/download.json && grep -Eq "\"state\"[[:space:]]*:[[:space:]]*\"(ready|error)\"" /tmp/fwupdate/download.json' && break
        sleep 1
    done
    sum="$(sha256sum < "$FWU_IMG" | cut -d' ' -f1)"
    fwu_json /tmp/fwupdate/download.json "s['state'] == 'ready' and s.get('rollback') is True and s['tag'] == '$FWU_OLD'
        and s['valid'] is True and s['allow_backup'] is True and s['sha256'] == '$sum'
        and 'before_drop' in s.get('mem', {}) and s['mem']['available'] >= s['mem']['needed']" || { fwu_unstub_platform; return 1; }
    r 'cp /sbin/sysupgrade /tmp/sysupgrade.real; printf "#!/bin/sh\necho \"\$0 \$@\" >> /tmp/fwu-sysupgrade-call.log\nexit 0\n" > /sbin/sysupgrade; chmod +x /sbin/sysupgrade; rm -f /tmp/fwu-sysupgrade-call.log' || { fwu_unstub_platform; return 1; }
    out="$(fwu_call rollback_install '{"tag":"'"$FWU_OLD"'","packages":false}')" || true
    if ! printf '%s' "$out" | grep -Eq '"result"[[:space:]]*:[[:space:]]*"ok"'; then
        r 'mv /tmp/sysupgrade.real /sbin/sysupgrade' || true
        echo "rollback_install: $out"
        fwu_unstub_platform
        return 1
    fi
    sleep 3
    r 'grep -q "/tmp/fwupdate/firmware.bin" /tmp/fwu-sysupgrade-call.log'
    local called=$?
    r 'mv /tmp/sysupgrade.real /sbin/sysupgrade' || true
    [ "$called" = 0 ] || { echo "sysupgrade stub not called: $(r 'cat /tmp/fwu-sysupgrade-call.log' 2>&1)"; fwu_unstub_platform; return 1; }
    r 'rm -rf /tmp/fwupdate/firmware.bin /tmp/fwupdate/download.json /tmp/fwu-sysupgrade-call.log' || return 1
    fwu_unstub_platform
}
# The test server stopped: no connection (exit code 2), and the page keeps what the last check found
t_fwu_no_connection() {
    fwu_stop
    r '/usr/libexec/fwupdate check; [ $? = 2 ]' || return 1
    fwu_json /tmp/fwupdate/status.json 's["error"] == "network" and s["latest"]["tag"] == "'"$FWU_TAG"'"'
}

# --- The off switch: off, the module does nothing at all; on again it checks at once
t_fwu_switch_off() {
    local out rc=0
    out="$(r "ubus call luci.fwupdate module '{\"on\":false}'")" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys; assert json.load(sys.stdin) == {"result": "ok"}' || return 1
    r 'test "$(uci -q get fwupdate.settings.disabled)" = 1 &&
       test "$(uci -q get fwupdate.settings.enabled)" = 0 &&
       test "$(uci -q get fwupdate.settings.notify)" = 0' || return 1
    sleep 1
    wait_for 10 fwu_daemon_gone || { echo "the daemon runs with the module off"; return 1; }
    r 'test ! -e /tmp/fwupdate' || return 1
    r 'ubus call luci.fwupdate status' | python3 -c 'import json, sys
s = json.load(sys.stdin)
assert s.get("off") is True and s["build"]["name"] == "Archer A5 v4 / C50 v4", s
assert s["build"]["features"]["packages"] is False and s["build"]["features"]["self_update"] is True, s' || return 1
    out="$(r "ubus call luci.fwupdate check '{\"max_age\":0}'")" || return 1
    printf '%s' "$out" | grep -Eq '"error"[[:space:]]*:[[:space:]]*"off"' || { echo "check: $out"; return 1; }
    out="$(r "ubus call luci.fwupdate call '{\"method\":\"download_start\",\"args\":{}}'")" || return 1
    printf '%s' "$out" | grep -Eq '"error"[[:space:]]*:[[:space:]]*"off"' || { echo "call: $out"; return 1; }
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || rc=$?
    [ "$rc" = 1 ] || { echo "check with the module off exited $rc: $out"; return 1; }
    r 'logread | grep -q "build updates are off"' || return 1
    r 'test ! -e /tmp/fwupdate' || return 1
}
t_fwu_switch_on() {
    local out
    fwu_prev_fixture || return 1
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || return 1
    fwu_serve || return 1
    out="$(r "ubus call luci.fwupdate module '{\"on\":true}'")" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys; assert json.load(sys.stdin) == {"result": "ok"}'
    r 'test -z "$(uci -q get fwupdate.settings.disabled)" &&
       test "$(uci -q get fwupdate.settings.enabled)" = 1 &&
       test "$(uci -q get fwupdate.settings.notify)" = 1' || return 1
    wait_for 15 fwu_daemon || { echo "no daemon after turning on"; return 1; }
    r 'for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do [ -f /tmp/fwupdate/status.json ] && [ ! -e /tmp/fwupdate/checking ] && break; sleep 1; done; true' >/dev/null
    fwu_json /tmp/fwupdate/status.json 's["latest"]["tag"] == "'"$FWU_TAG"'" and s["update"] is True' || return 1
    r '/etc/init.d/fwupdate stop' >/dev/null
    wait_for 30 fwu_idle || true
}

# --- The updater updates itself: a signed package with each release, its verification and
# activation, the bad marks and the flash cache. The bench makes throwaway usign key pairs under
# $W and builds test packages from copies of the source tree; neither key enters the repository
# or logs/.
SELF_R13="v25.12.7-a5v4-r13"
SELF_DIR="$W/fwu-self"
self_install_key() {
    local fp
    fp="$("$FWU_USIGN" -F -p "$SELF_DIR/pub")" || return 1
    r "mkdir -p /usr/share/fwupdate/keys && cat > /usr/share/fwupdate/keys/$fp" < "$SELF_DIR/pub"
}
self_serve_pkg() { # <tag> <archive>: serve the archive under the URL of the generator
    local dir="$FWU_SRV/releases/download/$1"
    mkdir -p "$dir" || return 1
    ln -sfn "$(realpath "$2")" "$dir/fwupdate-$1.tar.gz"
}
self_write_release() { # <tag> <archive>
    self_serve_pkg "$1" "$2" || return 1
    fwu_release "$1" "$FWU_SRV/release.json" - "$2"
}
self_updater_json() { # <python expression of s>
    local out
    out="$(r '/usr/libexec/fwupdate updater status')" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys
try:
    s = json.load(sys.stdin)
except Exception:
    sys.exit(1)
if not eval("(" + sys.argv[1] + ")"):
    print(json.dumps(s)[:600])
    sys.exit(1)' "$1"
}
self_refused() { # <tag> <code> <name>
    local tag="$1" code="$2" name="$3" rc=0 out
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || rc=$?
    [ "$rc" -eq 0 ] || { echo "$name: check exited $rc: $out"; return 1; }
    self_updater_json "s['active'] is None and s['error'] == '$code'" || return 1
    r "logread | grep -q 'updater $tag refused: $code'" ||
        { echo "$name: no 'updater $tag refused: $code' log line: $(r 'logread -e fwupdate | tail -n 5')"; return 1; }
    r 'test ! -e /tmp/fwupdate/updater && test ! -e /tmp/fwupdate/updater.new && test ! -e /tmp/fwupdate/updater.tar.gz' ||
        { echo "$name: package files left in /tmp/fwupdate: $(r 'find /tmp/fwupdate -maxdepth 1 -name "updater*"')"; return 1; }
}
self_prepare_host() {
    local spec name tag
    [ -x "$FWU_USIGN" ] || { echo "missing usign at $FWU_USIGN"; return 1; }
    rm -rf "$SELF_DIR"
    mkdir -p "$SELF_DIR"
    chmod 700 "$SELF_DIR"
    (umask 077; "$FWU_USIGN" -G -p "$SELF_DIR/pub" -s "$SELF_DIR/sec" -c "QEMU bench updater key") || return 1
    (umask 077; "$FWU_USIGN" -G -p "$SELF_DIR/other.pub" -s "$SELF_DIR/other.sec" -c "QEMU bench other key") || return 1
    for spec in "good $FWU_TAG" "broken $SELF_R13"; do
        name="${spec%% *}"; tag="${spec#* }"
        rm -rf "$SELF_DIR/src-$name"
        cp -a package/a5v4/luci-app-fwupdate "$SELF_DIR/src-$name" || return 1
        python3 - "$SELF_DIR/src-$name" "$name" <<'PY' || return 1
import sys
from pathlib import Path
d, name = Path(sys.argv[1]), sys.argv[2]
marker = f"warn('fwupdate-package {name} ' + (args[0] || '') + '\\n');"
for fn in ('cli_fwupdate.uc', 'cli_packages.uc'):
    p = d / 'root/usr/share/ucode/fwupdate' / fn
    s = p.read_text()
    old = 'export function main(args) {\n'
    assert old in s
    s = s.replace(old, old + '  ' + marker + '\n', 1)
    if fn == 'cli_fwupdate.uc':
        assert 'const rpc_methods = {};' in s
        s = s.replace('const rpc_methods = {};', "const rpc_methods = { ping: (args) => ({ pong: true }) };", 1)
        if name == 'broken':
            assert 'return check();' in s
            s = s.replace('return check();', "die('broken package check');", 1)
    p.write_text(s)
p = d / 'htdocs/luci-static/resources/fwupdate/page.js'
s = p.read_text()
h2 = "E('h2', name ? _('%s build updates').format(name) : _('Build updates')),"
assert h2 in s
plain = "E('div', { 'class': 'cbi-map-descr' }, _('This page comes from the updater package')),"
if plain not in s:
    s = s.replace(h2, h2 + '\n\t\t\t\t\t' + plain, 1)
p.write_text(s)
p = d / 'po/ru/fwupdate.po'
s = p.read_text()
if 'This page comes from the updater package' not in s:
    s += '\nmsgid "This page comes from the updater package"\nmsgstr "Эта страница пришла из пакета апдейтера"\n'
    p.write_text(s)
PY
        python3 .github/scripts/fwupdate-updater.py --src "$SELF_DIR/src-$name" \
            --config a5v4.config --tag "$tag" --out "$SELF_DIR/fwupdate-$tag.tar.gz" \
            --sign-key "$SELF_DIR/sec" --verify-keys "$(tail -n 1 "$SELF_DIR/pub")" \
            --usign "$FWU_USIGN" || return 1
    done
    python3 .github/scripts/fwupdate-updater.py --src "$SELF_DIR/src-good" \
        --config a5v4.config --tag "$FWU_TAG" --out "$SELF_DIR/wrongsig.tar.gz" \
        --sign-key "$SELF_DIR/other.sec" --usign "$FWU_USIGN" || return 1
    self_serve_pkg "$FWU_TAG" "$SELF_DIR/fwupdate-$FWU_TAG.tar.gz" || return 1
    self_serve_pkg "$SELF_R13" "$SELF_DIR/fwupdate-$SELF_R13.tar.gz" || return 1
}
self_new_boot_wait() { # <old boot id> <limit-s>
    local old="$1" limit="${2:-400}" id deadline
    deadline=$(( $(date +%s) + limit ))
    while [ "$(date +%s)" -lt "$deadline" ]; do
        id="$(r 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null || true)"
        [ -n "$id" ] && [ "$id" != "$old" ] && return 0
        sleep 2
    done
    echo "the router did not come back with a new boot id within $limit s"
    return 1
}
self_reboot_wait() { # <command>
    local old
    old="$(r 'cat /proc/sys/kernel/random/boot_id')" || return 1
    r "$1" >/dev/null 2>&1 || true
    self_new_boot_wait "$old" 400 || return 1
    wait_for 120 r true || return 1
    wait_for 60 wan_up || true
}
# Without any key in the image (PUBKEYS empty) a signed package in release.json is not fetched
# or run: the built-in code runs and check still succeeds
t_fwu_no_key() {
    local n0 n1 out
    self_write_release "$FWU_TAG" "$SELF_DIR/fwupdate-$FWU_TAG.tar.gz" || return 1
    n0="$(fwu_srv_count "/fwupdate-$FWU_TAG.tar.gz")"
    r 'test ! -e /usr/share/fwupdate/keys' || { echo "a keys directory exists in the image"; return 1; }
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || { echo "check failed: $out"; return 1; }
    n1="$(fwu_srv_count "/fwupdate-$FWU_TAG.tar.gz")"
    [ "$n1" -eq "$n0" ] || { echo "the package was requested without a key: $n0 -> $n1"; return 1; }
    self_updater_json "s['active'] is None and s['error'] is None and s['bad'] == []" || return 1
    r 'test ! -e /tmp/fwupdate/updater && test ! -e /tmp/fwupdate/updater.tar.gz && test ! -e /usr/lib/fwupdate/updater.tar.gz' || return 1
}
t_fwu_self_taken() {
    local out
    self_write_release "$FWU_TAG" "$SELF_DIR/fwupdate-$FWU_TAG.tar.gz" || return 1
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || { echo "check failed: $out"; return 1; }
    self_updater_json "s['active'] == '$FWU_TAG' and s['source'] == 'download' and s['error'] is None" || return 1
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || { echo "second check failed: $out"; return 1; }
    printf '%s' "$out" | grep -q 'fwupdate-package good check' ||
        { echo "the package check marker is missing: $out"; return 1; }
    out="$(r "ubus call luci.fwupdate source '{\"path\":\"htdocs/fwupdate/page.js\"}'")" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys
d = json.load(sys.stdin)
assert d.get("tag") == sys.argv[1], d
assert "This page comes from the updater package" in d.get("source", ""), d' "$FWU_TAG" || return 1
    out="$(r "ubus call luci.fwupdate call '{\"method\":\"ping\",\"args\":{}}'")" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys
assert json.load(sys.stdin).get("pong") is True' || return 1
    r "logread | grep -q 'updater $FWU_TAG active'"
}
t_fwu_self_wrong_sig() {
    r '/usr/libexec/fwupdate updater drop' >/dev/null 2>&1 || true
    self_updater_json "s['active'] is None" || return 1
    self_write_release "$FWU_TAG" "$SELF_DIR/wrongsig.tar.gz" || return 1
    self_refused "$FWU_TAG" signature "wrong signature"
}
t_fwu_self_crash_fallback() {
    local out rc=0 n0 n1
    r '/usr/libexec/fwupdate updater drop' >/dev/null 2>&1 || true
    self_write_release "$SELF_R13" "$SELF_DIR/fwupdate-$SELF_R13.tar.gz" || return 1
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || { echo "check to take the broken package failed: $out"; return 1; }
    self_updater_json "s['active'] == '$SELF_R13' and s['source'] == 'download'" || return 1
    r 'test -f /usr/lib/fwupdate/updater.tar.gz' || { echo "no cache for the broken package"; return 1; }
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || rc=$?
    [ "$rc" -eq 0 ] || { echo "check after the crash exited $rc: $out"; return 1; }
    printf '%s' "$out" | grep -q 'fwupdate-package broken check' || { echo "the broken package did not run: $out"; return 1; }
    fwu_json /tmp/fwupdate/status.json "s['update'] is True and s['latest']['tag'] == '$SELF_R13' and s['error'] is None" || return 1
    r "logread | grep -Eq 'updater $SELF_R13 failed in check: exit [0-9]+'" ||
        { echo "no crash log line: $(r 'logread -e fwupdate | tail -n 5')"; return 1; }
    self_updater_json "s['active'] is None and '$SELF_R13' in s['bad']" || return 1
    r 'test ! -e /usr/lib/fwupdate/updater.tar.gz' || { echo "cache stayed after the crash"; return 1; }
    n0="$(fwu_srv_count "fwupdate-$SELF_R13.tar.gz")"
    self_reboot_wait 'reboot' || return 1
    r '/etc/init.d/fwupdate stop' >/dev/null 2>&1 || true
    wait_for 30 fwu_idle || true
    self_updater_json "s['active'] is None and '$SELF_R13' in s['bad']" || return 1
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || rc=$?
    [ "$rc" -eq 0 ] || { echo "check after reboot exited $rc: $out"; return 1; }
    printf '%s' "$out" | grep -q 'fwupdate-package' && { echo "a package ran after the crash mark: $out"; return 1; }
    n1="$(fwu_srv_count "fwupdate-$SELF_R13.tar.gz")"
    [ "$n1" -eq "$n0" ] || { echo "the bad tag was fetched again: $n0 -> $n1"; return 1; }
    self_updater_json "s['active'] is None and '$SELF_R13' in s['bad']"
}
t_fwu_self_cache_reboot() {
    local out a
    self_write_release "$FWU_TAG" "$SELF_DIR/fwupdate-$FWU_TAG.tar.gz" || return 1
    out="$(r '/usr/libexec/fwupdate check' 2>&1)" || { echo "check to take good failed: $out"; return 1; }
    self_updater_json "s['active'] == '$FWU_TAG' and s['source'] == 'download'" || return 1
    r 'test -f /usr/lib/fwupdate/updater.tar.gz && test -f /usr/lib/fwupdate/updater.json' ||
        { echo "the cache is missing before the reboot"; return 1; }
    fwu_stop
    self_reboot_wait 'reboot' || return 1
    r '/etc/init.d/fwupdate stop' >/dev/null 2>&1 || true
    wait_for 30 fwu_idle || true
    for a in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        self_updater_json "s['active'] == '$FWU_TAG' and s['source'] == 'cache'" 2>/dev/null && break
        sleep 2
    done
    self_updater_json "s['active'] == '$FWU_TAG' and s['source'] == 'cache' and s['error'] is None" || return 1
    r 'test -f /usr/lib/fwupdate/updater.tar.gz' || { echo "cache gone after the reboot"; return 1; }
    out="$(r "ubus call luci.fwupdate source '{\"path\":\"htdocs/fwupdate/page.js\"}'")" || return 1
    printf '%s' "$out" | python3 -c 'import json, sys
d = json.load(sys.stdin)
assert d.get("tag") == sys.argv[1] and "This page comes from" in d.get("source", ""), d' "$FWU_TAG" || return 1
    fwu_serve || return 1
}
fwu_cleanup() {
    fwu_stop
    r 'uci -q delete fwupdate.settings.url; uci commit fwupdate; cp /rom/etc/a5v4_release /etc/a5v4_release
       cp /rom/usr/lib/os-release /usr/lib/os-release
       [ -f /tmp/sysupgrade.real ] && mv /tmp/sysupgrade.real /sbin/sysupgrade
       rm -rf /tmp/fwupdate /usr/lib/fwupdate /usr/share/fwupdate/keys /lib/upgrade/zz-bench.sh
       rm -f /root/.curlrc /tmp/fwu-watch.log /tmp/fwu-watch.uc /tmp/fwu-sysupgrade-call.log
       /etc/init.d/fwupdate start' >/dev/null
}
# The release name in the firmware version, which 99-a5v4-defaults sets on every flash: LuCI's
# Overview shows the description of "ubus call system board"
board_desc() { r 'ubus call system board' | sed -n 's/.*"description": "\(.*\)".*/\1/p'; }
# The bench image is a local build: no release, the version as built
t_relname_local() {
    r 'cmp -s /usr/lib/os-release /rom/usr/lib/os-release' || { echo "os-release changed"; return 1; }
    board_desc | grep -q '^OpenWrt ' && ! board_desc | grep -q 'a5v4-r'
}
# With the release r1 in /etc/a5v4_release, as after a flash; a second run does not add it again
t_relname_release() {
    r 'sh /rom/etc/uci-defaults/99-a5v4-defaults' >/dev/null 2>&1
    board_desc | grep -q '^OpenWrt .* a5v4-r1$' || { board_desc; return 1; }
}
t_relname_once() {
    r 'sh /rom/etc/uci-defaults/99-a5v4-defaults' >/dev/null 2>&1
    [ "$(board_desc | grep -o 'a5v4-r1' | wc -l)" = 1 ] || { board_desc; return 1; }
}

# --- UI mode (--ui <minutes>): instead of the checks, keep the twin up with the release server
# and forward the guest's LuCI to TCP 127.0.0.1:18080 of the bench's own (the container's)
# network namespace, so the page opens in a browser through a tunnel. $W/ui.txt says how to
# run a guest command, serve release.json for another tag and stop the session.
ui_guest_helper() {
    cat > "$W/ui-guest.sh" <<EOF
#!/bin/sh
# Run a command in the QEMU guest as root, from the bench's container and checkout root:
#   sh tmp/qemu-bench/ui-guest.sh '<guest command>'
exec nsenter --net="/proc/\$(cat "$W/ns-lan.pid")/ns/net" -- \
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o BatchMode=yes -o ConnectTimeout=5 root@192.168.1.1 "\$@"
EOF
    chmod 755 "$W/ui-guest.sh"
    cat > "$W/ui-release.sh" <<EOF
#!/bin/sh
# Write a release tag for the update page; the bench writes release.json for it with its own
# fwu_release. In the bench's container, from the checkout root:
#   sh tmp/qemu-bench/ui-release.sh <tag>
[ -n "\$1" ] || { echo "usage: ui-release.sh <release tag>" >&2; exit 1; }
printf '%s\n' "\$1" > "$W/ui-tag"
EOF
    chmod 755 "$W/ui-release.sh"
}
ui_forward() {
    socat TCP-LISTEN:18080,bind=127.0.0.1,reuseaddr,fork \
        "EXEC:'nsenter --net=/proc/$(cat "$W/ns-lan.pid")/ns/net -- socat STDIO TCP:192.168.1.1:80'" \
        >> "$W/ui-socat.log" 2>&1 &
    echo "$!" > "$W/ui-socat.pid"
    sleep 1
    kill -0 "$(cat "$W/ui-socat.pid")" 2>/dev/null
}
ui_run() {
    local deadline now tag out
    section "UI mode"
    r '/etc/init.d/fwupdate stop' >/dev/null 2>&1 || true
    wait_for 120 fwu_idle || true
    mkdir -p "$FWU_SRV"
    if ! fwu_prev_fixture || ! fwu_play_prev || ! fwu_release "$FWU_TAG" "$FWU_SRV/release.json" || ! fwu_serve; then
        result "FAIL  the release server with release.json starts"
        FAILS=$((FAILS + 1))
        fwu_stop
        return 1
    fi
    if out="$(r '/usr/libexec/fwupdate check' 2>&1)"; then
        result "PASS  fwupdate check in the guest; the update page offers $FWU_TAG"
    else
        result "FAIL  fwupdate check in the guest"
        printf '%s\n' "$out" | tail -n 8 | sed 's/^/      /' | tee -a "$RESULTS"
        FAILS=$((FAILS + 1))
        fwu_stop
        return 1
    fi
    r 'ubus call luci.fwupdate discard' >/dev/null 2>&1 || true
    ui_guest_helper
    if ! ui_forward; then
        result "FAIL  the LuCI forwarder on 127.0.0.1:18080 starts"
        FAILS=$((FAILS + 1))
        fwu_stop
        return 1
    fi
    result "PASS  the LuCI forwarder listens on TCP 127.0.0.1:18080 of the bench's network namespace"
    deadline=$(( $(date +%s) + UI_MINUTES * 60 ))
    cat > "$W/ui.txt" <<EOF
QEMU bench UI mode: the twin is up with its release server; its LuCI is forwarded.

  LuCI:  http://127.0.0.1:18080/cgi-bin/luci — login root with an empty password.
         That is TCP 127.0.0.1:18080 of the bench's own (the container's) network namespace;
         from another machine reach it through a tunnel to this port.

  Until: ${UI_MINUTES} minutes ($(date -u -d "@$deadline" '+%F %T') UTC), or until ui.stop appears.

  Commands in the bench's container, from the checkout root:
      sh tmp/qemu-bench/ui-guest.sh '<guest command>'   # run <command> in the guest as root
      sh tmp/qemu-bench/ui-release.sh <tag>             # write release.json for another tag
      touch tmp/qemu-bench/ui.stop                      # end the session

  Release server: ${FWU_URL} serves tmp/qemu-bench/fwu-srv; the released file is
      tmp/qemu-bench/fwu-srv/release.json   (now $FWU_TAG; the router plays $FWU_PREV)
EOF
    while :; do
        [ -e "$W/ui.stop" ] && break
        now="$(date +%s)"
        [ "$now" -ge "$deadline" ] && break
        if [ -s "$W/ui-tag" ]; then
            tag="$(tr -d ' \t\r\n' < "$W/ui-tag")"
            rm -f "$W/ui-tag"
            case "$tag" in
                ''|*[!A-Za-z0-9._-]*)
                    result "INFO  ui: ignored the release request '$tag'" ;;
                *)
                    if fwu_release "$tag" "$FWU_SRV/release.json"; then
                        result "INFO  ui: release.json now offers $tag"
                        r '/usr/libexec/fwupdate check' >/dev/null 2>&1 || true
                    else
                        result "INFO  ui: writing release.json for '$tag' failed"
                    fi ;;
            esac
        fi
        sleep 2
    done
    if [ -e "$W/ui.stop" ]; then
        result "INFO  ui: stopped with ui.stop"
    else
        result "INFO  ui: the ${UI_MINUTES} minutes are over"
    fi
    kill "$(cat "$W/ui-socat.pid")" 2>/dev/null || true
    fwu_stop
    return 0
}

# --- PPPoE
wan_pppoe() {
    r "uci set network.wan.proto=pppoe; uci set network.wan.username=bench; uci set network.wan.password=bench
       uci commit network; /etc/init.d/network reload" >/dev/null
}
pppoe_addr() { r 'ubus call network.interface.wan status' | grep -q '"address": "10\.64\.0\.'; }
t_pppoe_up() { wait_for 90 pppoe_addr; }

# --- L2TP (on top of the DHCP WAN)
l2tp_addr() { r 'ubus call network.interface.l2tp status' 2>/dev/null | grep -q '"address": "10\.65\.0\.'; }
l2tp_gone() { ! l2tp_addr; }
l2tp_uci_add() {
    r "uci set network.l2tp=interface; uci set network.l2tp.proto=l2tp
       uci set network.l2tp.server=192.0.2.1; uci set network.l2tp.username=bench
       uci set network.l2tp.password=bench
       for z in \$(uci show firewall | sed -n \"s/^firewall\\.\\([^.]*\\)\\.name='wan'\$/\\1/p\"); do
           uci add_list firewall.\$z.network=l2tp
       done
       uci commit; sync
       ${1:+/etc/init.d/network reload; fw4 -q reload}" >/dev/null
}
l2tp_uci_del() {
    r "uci -q delete network.l2tp
       for z in \$(uci show firewall | sed -n \"s/^firewall\\.\\([^.]*\\)\\.name='wan'\$/\\1/p\"); do
           uci -q del_list firewall.\$z.network=l2tp
       done
       uci commit; /etc/init.d/network reload; fw4 -q reload" >/dev/null
    wait_for 60 t_wan_dhcp || true
}
t_l2tp_idle() {
    ! r 'pidof xl2tpd' >/dev/null 2>&1 || { echo "xl2tpd is running at idle"; return 1; }
    ! mod_loaded l2tp_ppp && ! mod_loaded l2tp_core || { echo "l2tp module loaded at idle"; return 1; }
}
t_l2tp_up() {
    wait_for 90 l2tp_addr || { r 'logread | tail -n 20'; return 1; }
    mod_loaded l2tp_ppp && mod_loaded l2tp_core || { echo "l2tp kernel modules missing"; r 'lsmod'; return 1; }
    r 'logread' | grep -q 'Using l2tp kernel support\.' || { echo "xl2tpd did not report kernel support"; r 'logread | grep xl2tpd | tail -n 10'; return 1; }
    r 'ping -c 3 -W 2 -I l2tp-l2tp 10.65.0.1'
}
t_l2tp_down() {
    r 'ifdown l2tp' >/dev/null
    wait_for 30 l2tp_gone || { r 'ubus call network.interface.l2tp status'; return 1; }
}

# --- WAN link watch (a5v4-wan-watch): malta has no switch (eth1 is a card of its own), so at
# idle the service waits without polling; the tests use the test-only link_file and interval
# options in /etc/config/a5v4.
WW_LINK=/tmp/bench-wan-link
ww_daemon_idle() { r "pgrep -f '^/bin/sh /usr/libexec/a5v4-wan-watch idle'" | grep -q .; }
ww_daemon_watch() { r "pgrep -f '^/bin/sh /usr/libexec/a5v4-wan-watch watch '" | grep -q .; }
ww_daemon_any() { r "pgrep -f '^/bin/sh /usr/libexec/a5v4-wan-watch '" | grep -q .; }
ww_daemon_mem() {
    r 'd=$(pgrep -f "^/bin/sh /usr/libexec/a5v4-wan-watch " | head -n 1)
       for p in $d $(grep -l "^PPid:[[:space:]]*$d\$" /proc/[0-9]*/status 2>/dev/null | cut -d/ -f3); do
           printf "%s %s/%s kB, page tables %s kB; " "$(cat /proc/$p/comm)" \
               "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmPTE:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
       done'
}
# --- watchcat: off until a rule is added (the build ships an empty /etc/config/watchcat); its LuCI
# page and the Russian translation are in the image. The rule of the check reboots after 6 h without a
# reply from 8.8.8.8 (no route there on the bench, but a run is far shorter) and is removed again.
wc_pid() { r "pgrep -f '^/bin/sh /usr/bin/watchcat.sh '" | head -n 1; }
wc_mem() {
    r 'd=$(pgrep -f "^/bin/sh /usr/bin/watchcat.sh " | head -n 1)
       for p in $d $(grep -l "^PPid:[[:space:]]*$d\$" /proc/[0-9]*/status 2>/dev/null | cut -d/ -f3); do
           printf "%s %s/%s kB, page tables %s kB; " "$(cat /proc/$p/comm)" \
               "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" \
               "$(sed -n "s/^VmPTE:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
       done'
}
t_watchcat() {
    [ -z "$(wc_pid)" ] || { echo "watchcat runs without a rule"; r 'ps w | grep watchcat'; return 1; }
    [ -z "$(r 'uci -q show watchcat')" ] || { echo "watchcat has a rule by default: $(r 'uci -q show watchcat')"; return 1; }
    r '[ -f /www/luci-static/resources/view/watchcat.js ] && [ -f /usr/share/luci/menu.d/luci-app-watchcat.json ] &&
       [ -f /usr/share/rpcd/acl.d/luci-app-watchcat.json ] && [ -f /usr/lib/lua/luci/i18n/watchcat.ru.lmo ]' ||
        { echo "the LuCI page of watchcat or its Russian translation is missing"; return 1; }
}
wc_rule_running() { r "pgrep -f '^/bin/sh /usr/bin/watchcat.sh ping_reboot 21600 30 8.8.8.8 '" | grep -q .; }
t_watchcat_rule() {
    r 'w=$(uci add watchcat watchcat); uci set watchcat.$w.mode=ping_reboot; uci set watchcat.$w.period=6h
       uci set watchcat.$w.pinghosts=8.8.8.8; uci set watchcat.$w.forcedelay=30; uci commit watchcat
       /etc/init.d/watchcat restart' >/dev/null
    wait_for 10 wc_rule_running ||
        { echo "watchcat did not start with a rule"; r 'ps w | grep watchcat'; return 1; }
}
t_watchcat_rule_off() {
    r 'uci -q delete watchcat.@watchcat[0]; uci commit watchcat; /etc/init.d/watchcat restart' >/dev/null
    sleep 2
    [ -z "$(wc_pid)" ] || { echo "watchcat still runs without a rule"; return 1; }
}
t_ww_idle() {
    ww_daemon_idle || { echo "a5v4-wan-watch is not idle"; r "ps w | grep wan-watch"; return 1; }
    ! ww_daemon_watch || { echo "a5v4-wan-watch is polling without a switch"; return 1; }
    [ -z "$(r '/usr/libexec/a5v4-wan-watch detect')" ] || { echo "detect found a switch on malta"; return 1; }
}
t_ww_confirm_short() {
    local pid0 pid1 logs
    pid0="$(r 'pidof udhcpc')"
    [ -n "$pid0" ] || { echo "no udhcpc"; return 1; }
    # Four 3 s drops spaced 13 s apart (3 s down, 10 s up) cover every phase of the 10 s cycle
    # while keeping each 5 s confirmation check inside an up window.
    r "i=0
       while [ \$i -lt 4 ]; do
           echo '0 down' > $WW_LINK
           sleep 3
           echo '0 up' > $WW_LINK
           [ \$i -lt 3 ] && sleep 10 || sleep 6
           i=\$((i + 1))
       done"
    pid1="$(r 'pidof udhcpc')"
    logs="$(r 'logread -e a5v4-wan-watch')"
    [ "$pid0" = "$pid1" ] && [ -z "$logs" ] || {
        echo "restarted on 3 s short drops: pid $pid0 -> $pid1, log: $logs"; return 1;
    }
}
t_ww_confirm_long() {
    local pid0 pid1 n1 n2 log_line
    pid0="$(r 'pidof udhcpc')"
    [ -n "$pid0" ] || { echo "no udhcpc"; return 1; }
    r "echo '0 down' > $WW_LINK"
    sleep 22
    r "echo '0 up' > $WW_LINK"
    udhcpc_restarted() {
        local p
        p="$(r 'pidof udhcpc' || true)"
        [ -n "$p" ] && [ "$p" != "$pid0" ] && t_wan_dhcp
    }
    wait_for 25 udhcpc_restarted || {
        echo "WAN did not restart after two-poll drop at 10 s (pid $pid0 -> $(r 'pidof udhcpc' || true))"
        r 'logread | tail -n 15'; return 1;
    }
    pid1="$(r 'pidof udhcpc')"
    n1="$(r 'logread -e a5v4-wan-watch | wc -l')"
    log_line="$(r 'logread -e a5v4-wan-watch' | tail -n 1)"
    [ "$n1" -eq 1 ] && echo "$log_line" | grep -Eq 'port 0 up after [2-9][0-9]* polls down, restarting:.*wan' || {
        echo "expected 1 restart log line, got $n1: $log_line"; return 1;
    }
    sleep 12
    n2="$(r 'logread -e a5v4-wan-watch | wc -l')"
    [ "$n2" -eq 1 ] && [ "$(r 'pidof udhcpc')" = "$pid1" ] || {
        echo "restarted more than once: lines $n1 -> $n2, pid $pid1 -> $(r 'pidof udhcpc')"; return 1;
    }
}
t_ww_steady() {
    local pid0 pid1 n0 n1
    pid0="$(r 'pidof udhcpc')"
    [ -n "$pid0" ] || { echo "no udhcpc"; return 1; }
    n0="$(r 'logread -e a5v4-wan-watch | wc -l')"
    sleep 11
    pid1="$(r 'pidof udhcpc')"
    n1="$(r 'logread -e a5v4-wan-watch | wc -l')"
    [ "$pid0" = "$pid1" ] && [ "$n0" = "$n1" ] || {
        echo "restarted while link stayed up: pid $pid0 -> $pid1, log lines $n0 -> $n1"; return 1;
    }
}
wan_addr_2xx() { wan_addr | grep -q '^192\.0\.2\.2[0-5][0-9]$'; }
t_ww_dhcp_recover() {
    local v6_before v6_after log_line
    v6_before="$(r 'pidof odhcp6c' || true)"
    r "echo '0 down' > $WW_LINK"
    sleep 7
    wan_dnsmasq_start 192.0.2.200 192.0.2.250
    r "echo '0 up' > $WW_LINK"
    wait_for 25 wan_addr_2xx || { echo "WAN did not get 192.0.2.2xx: $(wan_addr)"; r 'logread | tail -n 15'; return 1; }
    log_line="$(r 'logread -e a5v4-wan-watch' | tail -n 1)"
    echo "$log_line" | grep -Eq 'port 0 up after [2-9][0-9]* polls down, restarting:.*wan' || {
        echo "missing/unexpected log line: $log_line"; return 1;
    }
    if [ "$IPV6_KERNEL" = yes ]; then
        v6_after="$(r 'pidof odhcp6c' || true)"
        [ -n "$v6_before" ] && [ -n "$v6_after" ] && [ "$v6_before" != "$v6_after" ] || {
            echo "wan6 (odhcp6c) was not restarted: $v6_before -> $v6_after"; return 1;
        }
    fi
    t_nat_settled
}
t_ww_off() {
    r 'uci set a5v4.network.wan_watch=0; uci commit a5v4; /etc/init.d/a5v4-wan-watch reload' >/dev/null
    sleep 2
    ! ww_daemon_any || { echo "a5v4-wan-watch still running when disabled"; r 'ps w | grep wan-watch'; return 1; }
}
t_ww_control() {
    local old_addr new_addr
    old_addr="$(wan_addr)"
    echo "$old_addr" | grep -q '^192\.0\.2\.2[0-5][0-9]$' || { echo "unexpected initial addr: $old_addr"; return 1; }
    r "echo '0 down' > $WW_LINK"
    sleep 7
    wan_dnsmasq_start 192.0.2.100 192.0.2.150
    r "echo '0 up' > $WW_LINK"
    sleep 10
    new_addr="$(wan_addr)"
    [ "$old_addr" = "$new_addr" ] || { echo "address changed with service off: $old_addr -> $new_addr"; return 1; }
}
t_ww_pppoe() {
    local pid0
    wan_pppoe
    wait_for 90 pppoe_addr || { echo "PPPoE did not come up"; return 1; }
    pid0="$(r 'pidof pppd')"
    [ -n "$pid0" ] || { echo "no pppd"; return 1; }
    r "echo '0 down' > $WW_LINK"
    sleep 7
    r "echo '0 up' > $WW_LINK"
    pppd_restarted() {
        local p
        p="$(r 'pidof pppd' || true)"
        [ -n "$p" ] && [ "$p" != "$pid0" ] && pppoe_addr
    }
    wait_for 90 pppd_restarted || { echo "PPPoE did not recover (pid $pid0 -> $(r 'pidof pppd' || true))"; r 'logread | tail -n 15'; return 1; }
    t_nat_settled
}
t_ww_l2tp() {
    wan_dhcp
    wait_for 60 t_wan_dhcp || { echo "DHCP WAN not up before L2TP"; return 1; }
    l2tp_uci_add reload
    wait_for 90 l2tp_addr || { echo "L2TP did not come up before flap"; return 1; }
    r "echo '0 down' > $WW_LINK"
    sleep 7
    wan_dnsmasq_start 192.0.2.200 192.0.2.250
    r "echo '0 up' > $WW_LINK"
    wait_for 25 wan_addr_2xx || { echo "DHCP WAN did not recover to 2xx: $(wan_addr)"; return 1; }
    l2tp_ping() { l2tp_addr && r 'ping -c 2 -W 2 -I l2tp-l2tp 10.65.0.1' >/dev/null 2>&1; }
    wait_for 90 l2tp_ping || { echo "L2TP did not recover after WAN restart"; r 'logread | tail -n 20'; return 1; }
    r 'ping -c 3 -W 2 -I l2tp-l2tp 10.65.0.1'
}

# --- WireGuard (remote access to the router through a tunnel with a host on the WAN side)
wg_handshake() { nsx wan wg show wg0 latest-handshakes | awk '$2 > 0' | grep -q .; }
t_wg_handshake() { wait_for 60 wg_handshake; }
wg_up() { r 'ubus call network.interface.wg0 status' | grep -q '"up": true'; }
# SSH listens on the LAN address only (first-boot defaults): the host on the WAN side reaches it
# through the tunnel, which routes the LAN to the router
wg_ssh_once() { nsx wan ssh "${SSH_OPTS[@]}" root@192.168.1.1 true; }
t_wg_ssh() { wait_for 30 wg_ssh_once || wg_ssh_once; }

# --- Multicast from the WAN (IPTV): a stream on the WAN side, a receiver in the LAN. The build has
# no IPTV since 2026-11-06 (RESEARCH.md section 8); the igmpproxy and udpxy checks stay for an image
# that carries them again
MC_GROUP=239.255.1.1
MC_PORT=5004
mc_send() { # a stream from the WAN host for $1 seconds
    nsx wan python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 8)
s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton("192.0.2.1"))
end = time.time() + float(sys.argv[3])
while time.time() < end:
    s.sendto(b"bench-iptv" * 100, (sys.argv[1], int(sys.argv[2])))
    time.sleep(0.05)' "$MC_GROUP" "$MC_PORT" "$1" &
    MC_PID=$!
}
mc_receive() { # joins the group on the LAN client and waits for one datagram
    nsx lan python3 -c '
import socket, struct, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("", int(sys.argv[2])))
s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP,
             struct.pack("4s4s", socket.inet_aton(sys.argv[1]), socket.inet_aton("192.168.1.10")))
s.settimeout(15)
s.recv(2048)' "$MC_GROUP" "$MC_PORT"
}
# IPTV is off by default (first-boot defaults), with the upstream altnet 0.0.0.0/0: the package's
# 192.168.1.0/24 makes igmpproxy ignore the reports of LAN clients
t_iptv_default_off() {
    ! r '/etc/init.d/igmpproxy enabled' && r 'uci -q get igmpproxy.@phyint[0].altnet' | grep -qx '0.0.0.0/0' &&
        ! mc_receive
}
t_iptv_igmpproxy() { r '/etc/init.d/igmpproxy enable; /etc/init.d/igmpproxy restart' && sleep 3 && mc_receive; }
t_iptv_blocked() { r '/etc/init.d/igmpproxy stop' && sleep 3 && ! mc_receive; }
t_iptv_udpxy() {
    # udpxy receives on the WAN: multicast to the router itself needs an input rule there
    r "uci set udpxy.@udpxy[0].disabled=0; uci set udpxy.@udpxy[0].source=\$(uci -q get network.wan.device || echo eth1)
       uci commit udpxy; /etc/init.d/udpxy restart
       uci set firewall.iptv=rule; uci set firewall.iptv.name=Allow-IPTV-udpxy; uci set firewall.iptv.src=wan
       uci set firewall.iptv.proto=udp; uci set firewall.iptv.dest_ip=224.0.0.0/4; uci set firewall.iptv.target=ACCEPT
       uci commit firewall; fw4 -q reload" >/dev/null && sleep 3 &&
        [ "$(nsx lan curl -s --max-time 8 "http://192.168.1.1:4022/udp/$MC_GROUP:$MC_PORT" | head -c 1000 | wc -c)" -ge 1000 ]
}
# Without IPTV: no multicast routing in the kernel (IPv4 and IPv6), and a LAN client that joins a
# group gets nothing from the WAN
t_no_mroute() { ! r '[ -e /proc/net/ip_mr_vif ] || [ -e /proc/net/ip6_mr_vif ]'; }
t_no_mc_lan() { ! mc_receive; }

# --- Wi-Fi: an access point on one hwsim radio, a WPA2 client of it on the other
t_radios() { [ "$(r 'ls /sys/class/ieee80211 | wc -l')" -ge 2 ]; }
# The Wi-Fi defaults of a new installation (77_wireless with the CONFIG_PACKAGE_MAC80211_* of the
# seed): the radio and its access point on, country PA, the key of the seed, and per band
# 2.4 GHz WPA2 on channel 1 with 20 MHz, or 5 GHz WPA2/WPA3 (with SAE in hostapd) on channel 36
# with 80 MHz
wifi_defaults_radio() { # $1 = number of the radio
    local n="$1" band enc out
    band="$(r "uci -q get wireless.radio$n.band")"
    enc=psk2+ccmp
    [ "$band" = 5g ] && [ "$SAE" = yes ] && enc=sae-mixed
    out="$(r "uci -q get wireless.radio$n.disabled; uci -q get wireless.radio$n.country
              uci -q get wireless.default_radio$n.disabled; uci -q get wireless.default_radio$n.encryption
              uci -q get wireless.default_radio$n.key" | tr '\n' ' ')"
    [ "$out" = "0 PA 0 $enc 12345678 " ] || { echo "radio$n ($band): $out"; return 1; }
    out="$(r "uci -q get wireless.radio$n.channel; uci -q get wireless.radio$n.htmode" | tr '\n' ' ')"
    case "$band:$out" in
        "2g:1 HT20 "|"5g:36 VHT80 ") ;;
        6g:*) ;; # mac80211_hwsim offers 6 GHz, which the router does not have
        *) echo "radio$n: $band $out"; return 1 ;;
    esac
    r "uci -q get wireless.default_radio$n.ssid" | grep -q -- "-$band-$n" || { echo "radio$n: SSID"; return 1; }
    local acs_2g_bias="1:0.6 6:0.6 11:0.6"
    if [ "$band" = 2g ]; then
        [ "$(r "uci -q get wireless.radio$n.channels" | tr -d '\r\n')" = "1-11" ] || { echo "radio$n channels != 1-11"; return 1; }
        [ "$(r "uci -q get wireless.radio$n.hostapd_options" | tr -d '\r\n')" = "acs_num_scans=2" ] || { echo "radio$n hostapd_options != acs_num_scans=2"; return 1; }
        [ -z "$acs_2g_bias" ] || [ "$(r "uci -q get wireless.radio$n.acs_chan_bias" | tr -d '\r\n')" = "$acs_2g_bias" ] || { echo "radio$n bias mismatch"; return 1; }
    elif [ "$band" = 5g ]; then
        [ "$(r "uci -q get wireless.radio$n.acs_exclude_dfs" | tr -d '\r\n')" = "1" ] || { echo "radio$n acs_exclude_dfs != 1"; return 1; }
        [ -z "$(r "uci -q get wireless.radio$n.channels" | tr -d '\r\n')" ] || { echo "radio$n channels not empty"; return 1; }
        [ "$(r "uci -q get wireless.radio$n.hostapd_options" | tr -d '\r\n')" = "acs_num_scans=1 min_tx_power=15" ] || { echo "radio$n hostapd_options != acs_num_scans=1 min_tx_power=15"; return 1; }
    fi
}
# A stock config of the 2.4 and 5 GHz radios: a non-empty file with both bands.
stock_2g5g_ok() { [ -s "$1" ] && grep -q "option band '2g'" "$1" && grep -q "option band '5g'" "$1"; }
# A new installation gets the defaults: run 77_wireless by hand on the stock networks of 2.4 and
# 5 GHz. /tmp/wifi-stock-2g5g.conf is what mac80211.uc writes for a board file with one 2.4 and
# one 5 GHz radio (wifi_stock_prepare); it is used as it is, with no uci set, so that a changed
# default of OpenWrt is noticed. Fails when that file is empty or has no 2.4 or 5 GHz radio.
t_wifi_defaults_router_bands() {
    if ! stock_2g5g_ok "$W/wifi-stock-2g5g.txt"; then
        echo "the 2.4/5 GHz stock config is missing, empty or has no 2.4 and 5 GHz radios:"
        head -n 30 "$W/wifi-stock-2g5g.txt" 2>/dev/null
        return 1
    fi
    r "cp /tmp/wifi-stock-2g5g.conf /etc/config/wireless
       sh /rom/etc/uci-defaults/77_wireless" >/dev/null
    wifi_defaults_radio 0 && wifi_defaults_radio 1
}
# --- Wi-Fi defaults over kept settings
# The first boot must leave both networks as "wifi config" creates them: on hwsim the radios are
# on 6 GHz, where it writes the encryption owe, and 77_wireless leaves them alone (the router has
# no 6 GHz). wifi_stock_prepare rebuilds the stock config from the board file into
# /tmp/wifi-stock.conf (and $W/wifi-stock.conf), and the stock config of 2.4 and 5 GHz into
# /tmp/wifi-stock-2g5g.conf (and $W/wifi-stock-2g5g.conf): board.json cut to 2G for one radio
# and 5G for the other, mac80211.uc run on an absent config (not wifi config: its wifi-detect.uc
# writes the bands anew), then board.json and the live config go back.
wifi_stock_prepare() {
    r 'uci export wireless' > "$W/wifi-first-boot.txt" || return 1
    r 'cp /etc/config/wireless /tmp/wifi-live.conf
       rm -f /etc/config/wireless
       wifi config
       cp /etc/config/wireless /tmp/wifi-stock.conf
       uci export wireless
       cp /tmp/wifi-live.conf /etc/config/wireless
       rm -f /tmp/wifi-live.conf' > "$W/wifi-stock.txt" || return 1
    r 'cat /tmp/wifi-stock.conf' > "$W/wifi-stock.conf" || return 1
    cat > "$W/wifi-bands.uc" <<'EOF'
import { readfile, writefile } from "fs";
let b = json(readfile("/etc/board.json"));
let names = sort(keys(b.wlan ?? {}));
let bands = [ "2G", "5G" ];
for (let i = 0; i < length(names) && i < 2; i++) {
    let info = b.wlan[names[i]]?.info;
    if (!info?.bands?.[bands[i]])
        continue;
    let only = {};
    only[bands[i]] = info.bands[bands[i]];
    info.bands = only;
}
writefile("/etc/board.json", sprintf("%.J\n", b));
EOF
    r 'cat > /tmp/wifi-bands.uc' < "$W/wifi-bands.uc" || return 1
    r 'cp /etc/board.json /tmp/board.json.live
       cp /etc/config/wireless /tmp/wifi-live.conf
       ucode /tmp/wifi-bands.uc
       rm -f /etc/config/wireless
       touch /etc/config/wireless
       ucode /lib/wifi/mac80211.uc | uci -q batch
       cp /etc/config/wireless /tmp/wifi-stock-2g5g.conf
       uci export wireless
       cp /tmp/board.json.live /etc/board.json
       cp /tmp/wifi-live.conf /etc/config/wireless
       rm -f /tmp/board.json.live /tmp/wifi-live.conf /tmp/wifi-bands.uc' > "$W/wifi-stock-2g5g.txt" || return 1
    r 'cat /tmp/wifi-stock-2g5g.conf' > "$W/wifi-stock-2g5g.conf" || return 1
    [ -s "$W/wifi-first-boot.txt" ] && [ -s "$W/wifi-stock.txt" ] && [ -s "$W/wifi-stock.conf" ]
}
t_wifi_first_boot() {
    cmp -s "$W/wifi-first-boot.txt" "$W/wifi-stock.txt" && return 0
    echo "the first boot left a Wi-Fi config that differs from what wifi config creates:"
    diff -u "$W/wifi-stock.txt" "$W/wifi-first-boot.txt" | head -n 20
    return 1
}
# Without /etc/config/wireless the script creates the stock networks itself with "wifi config":
# the result equals the stock config and stays off (hwsim: 6 GHz, owe).
t_wifi_creates_stock() {
    r 'rm -f /etc/config/wireless
       sh /rom/etc/uci-defaults/77_wireless' >/dev/null || { echo "77_wireless failed"; return 1; }
    if ! r 'uci export wireless' > "$W/wifi-created.txt"; then
        echo "77_wireless left no /etc/config/wireless"
        return 1
    fi
    if ! cmp -s "$W/wifi-stock.txt" "$W/wifi-created.txt"; then
        echo "the config 77_wireless created differs from the stock config of wifi config:"
        diff -u "$W/wifi-stock.txt" "$W/wifi-created.txt" | head -n 20
        return 1
    fi
}
# Runs 77_wireless by hand over an edited copy of the stock config and expects uci export
# wireless to stay the same. stdin: the uci commands of the user's configuration; with $2 =
# archive an empty /sysupgrade.tgz is there while the script runs; $3 = base file (default
# /tmp/wifi-stock.conf).
wifi_kept_same() { # <case> [archive] [base file]
    local name="$1" archive="${2:-}" base="${3:-/tmp/wifi-stock.conf}"
    {
        printf '%s\n' 'rm -f /sysupgrade.tgz /tmp/sysupgrade.tar'
        printf 'cp %s /etc/config/wireless\n' "$base"
        cat
        printf '%s\n' 'uci commit wireless'
        if [ "$archive" = archive ]; then printf '%s\n' ': > /sysupgrade.tgz'; fi
    } | r 'sh -s' >/dev/null || return 1
    r 'uci export wireless' > "$W/wifi-before.txt" || return 1
    if ! r 'sh /rom/etc/uci-defaults/77_wireless' >/dev/null; then
        echo "77_wireless exited with an error ($name)"
        r 'rm -f /sysupgrade.tgz /tmp/sysupgrade.tar' >/dev/null 2>&1 || true
        return 1
    fi
    r 'uci export wireless' > "$W/wifi-after.txt" || return 1
    r 'rm -f /sysupgrade.tgz /tmp/sysupgrade.tar' >/dev/null 2>&1 || true
    if ! cmp -s "$W/wifi-before.txt" "$W/wifi-after.txt"; then
        echo "77_wireless changed the kept Wi-Fi settings ($name):"
        diff -u "$W/wifi-before.txt" "$W/wifi-after.txt" | head -n 20
        return 1
    fi
}
t_wifi_kept_open() {
    wifi_kept_same open <<'EOS'
uci set wireless.radio0.band=2g
uci set wireless.radio0.channel=6
uci set wireless.radio0.htmode=HT40
uci set wireless.radio0.country=US
uci set wireless.default_radio0.ssid=user-open
uci set wireless.default_radio0.encryption=none
uci set wireless.default_radio0.key=
uci set wireless.default_radio0.disabled=0
EOS
}
t_wifi_kept_owe() {
    wifi_kept_same owe <<'EOS'
uci set wireless.radio0.band=2g
uci set wireless.radio0.channel=11
uci set wireless.radio0.htmode=HT20
uci set wireless.radio0.country=DE
uci set wireless.default_radio0.ssid=user-owe
uci set wireless.default_radio0.encryption=owe
uci set wireless.default_radio0.key=
uci set wireless.default_radio0.disabled=0
EOS
}
t_wifi_kept_enterprise() {
    wifi_kept_same enterprise <<'EOS'
uci set wireless.radio0.band=5g
uci set wireless.radio0.channel=44
uci set wireless.radio0.htmode=VHT40
uci set wireless.radio0.country=GB
uci set wireless.default_radio0.ssid=user-enterprise
uci set wireless.default_radio0.encryption=wpa2
uci set wireless.default_radio0.key=
uci set wireless.default_radio0.auth_server=192.0.2.10
uci set wireless.default_radio0.auth_port=1812
uci set wireless.default_radio0.auth_secret=bench-secret
uci set wireless.default_radio0.disabled=0
EOS
}
t_wifi_kept_wifinet() {
    wifi_kept_same wifinet <<'EOS'
uci -q delete wireless.default_radio0
uci set wireless.wifinet0=wifi-iface
uci set wireless.wifinet0.device=radio0
uci set wireless.wifinet0.network=lan
uci set wireless.wifinet0.mode=ap
uci set wireless.wifinet0.ssid=user-wifinet
uci set wireless.wifinet0.encryption=psk2
uci set wireless.wifinet0.key=userpass123
uci set wireless.wifinet0.disabled=0
uci set wireless.radio0.band=2g
uci set wireless.radio0.channel=3
uci set wireless.radio0.htmode=HT20
uci set wireless.radio0.country=FR
uci set wireless.radio0.disabled=1
EOS
}
t_wifi_kept_untouched_archive() {
    wifi_kept_same untouched_archive archive /tmp/wifi-stock-2g5g.conf <<'EOS'
uci set wireless.radio0.channel=6
uci set wireless.radio0.htmode=HT40
uci set wireless.radio0.country=US
uci set wireless.radio1.channel=44
uci set wireless.radio1.htmode=VHT40
uci set wireless.radio1.country=DE
EOS
}
sta_connected() { r 'for d in $(ls /sys/class/net); do iw dev "$d" link 2>/dev/null; done' | grep -q 'Connected to'; }
sta_gone() { ! sta_connected; }
t_wifi_wpa2() {
    wait_for 120 sta_connected && return 0
    r 'iw dev; logread | grep -E "hostapd|wpa_supplicant|netifd" | tail -n 8'
    return 1
}
# The access point (radio0) and the client (radio1) with other encryptions: $1 of the access point,
# $2 of the client. A client with "sae" can only use WPA3.
t_wifi_assoc() {
    r "uci set wireless.default_radio0.encryption=$1; uci set wireless.default_radio1.encryption=$2
       uci commit wireless; wifi down" >/dev/null
    wait_for 60 sta_gone || { echo "the client did not go down"; return 1; }
    r 'wifi up' >/dev/null
    t_wifi_wpa2
}
# The interface wizard of travelmate (what LuCI runs) creates the uplink interface in the WAN zone,
# and without IPv6 no IPv6 uplink (feeds-patches/packages); then the configuration is put back
t_trm_wizard() {
    local out
    out="$(r '/etc/init.d/travelmate setup trm_wwan wan 100 >/dev/null 2>&1
              uci show network; uci show firewall; uci -q get travelmate.global.trm_iface')"
    r "uci -q delete network.trm_wwan; uci -q delete network.trm_wwan6
       for z in \$(uci show firewall | sed -n \"s/^firewall\\.\\([^.]*\\)\\.name='wan'\$/\\1/p\"); do
           uci -q del_list firewall.\$z.network=trm_wwan; uci -q del_list firewall.\$z.network=trm_wwan6
       done
       uci set travelmate.global.trm_enabled=0; uci -q delete travelmate.global.trm_iface
       uci commit; /etc/init.d/network reload; fw4 -q reload" >/dev/null
    echo "$out" | grep -qxF "network.trm_wwan.proto='dhcp'" || { echo "no trm_wwan"; return 1; }
    echo "$out" | grep "^firewall\..*\.network=" | grep -q "'trm_wwan'" || { echo "trm_wwan not in the WAN zone"; return 1; }
    echo "$out" | tail -n 1 | grep -qx trm_wwan || { echo "travelmate not set to trm_wwan"; return 1; }
    if [ "$IPV6_KERNEL" = no ]; then
        ! echo "$out" | grep -q "trm_wwan6" || { echo "trm_wwan6 without IPv6"; return 1; }
    fi
}

if [ -n "$UI_MINUTES" ]; then
    ui_run || true
    exit "$FAILS"
fi

if [ -n "$HOOK" ]; then
    log "Running $HOOK"
    # shellcheck source=/dev/null
    . "$HOOK"
    echo "Failed: $FAILS, skipped: $SKIPS" | tee -a "$RESULTS"
    exit "$FAILS"
fi

info "image: $(r 'cat /etc/openwrt_release' | sed -n "s/^DISTRIB_DESCRIPTION='\(.*\)'/\1/p"), kernel $(r 'uname -r')"
info "boot to SSH: $BOOT_SECS s (TCG emulation, not the speed of the router)"
IPV6_KERNEL="$(r '[ -d /proc/sys/net/ipv6 ] && echo yes || echo no')"
info "IPv6 in the kernel: $IPV6_KERNEL"
# Read 90 s after the boot, when the services have settled: right after SSH comes up the value moves
# by megabytes with what is being started and cached (RESEARCH.md, Method and sources)
uptime_90() { [ "$(r 'cut -d. -f1 /proc/uptime')" -ge 90 ]; }
wait_for 120 uptime_90 || true
info "memory 90 s after boot: $(r "grep -E 'MemTotal|MemAvailable' /proc/meminfo" | tr -s ' ' | tr '\n' ' ')"

section "System"
check "LAN card is eth0" t_lan_is_eth0
check "no unknown kernel symbols" t_no_unknown_symbols
check "first-boot scripts done" t_uci_defaults_done
if r '[ -f /rom/etc/uci-defaults/99-a5v4-defaults ]'; then
    check "first-boot defaults (offload, NTP server + DHCP option 42, WAN drops, SSH on the LAN)" t_first_boot_defaults
    check "root key login after a flash: group/other write removed, publickey auth in logread" t_key_login
else
    skip "first-boot defaults" "the image has no 99-a5v4-defaults"
fi
NETDEF="$(r '[ -f /rom/etc/init.d/a5v4-threaded-napi ] && echo yes || echo no')"
if [ "$NETDEF" = yes ]; then
    check "GRO: no gro option in /etc/config/network" t_gro_no_config
    check "GRO off on eth0" t_gro_off_eth0
    check "threaded NAPI on eth0" t_threaded_napi
else
    skip "GRO off and threaded NAPI" "the image does not set them"
fi
if r 'ls /lib/modules/*/mt7603e.ko' >/dev/null 2>&1; then
    check "router Wi-Fi drivers load (mt7603e, mt76x2e)" t_router_wifi_drivers
    check "mt76x02 and mt7603: delay interrupts by default (delay_int)" t_mt76_delay_int
    check "mt76x02: 5 GHz TX optimization switches by default (tx_opt)" t_mt76_tx_opt
else
    skip "router Wi-Fi drivers load" "the image has no mt7603e"
fi
if r '[ -x /usr/libexec/fwupdate ]'; then
    check "update checker at idle: runs, nothing downloaded" t_fwu_idle
    info "update check at idle: $(r 'cat /tmp/fwupdate/status.json 2>/dev/null || echo "none yet"' | cut -c1-200)"
else
    skip "update checker at idle" "the image has no luci-app-fwupdate"
fi
if r '[ -x /usr/bin/watchcat.sh ]'; then
    check "watchcat: off without a rule, LuCI page in Russian" t_watchcat
    check "watchcat: a rule starts it" t_watchcat_rule
    info "memory of watchcat asleep: $(wc_mem)(private/resident)"
    check "watchcat: removing the rule stops it" t_watchcat_rule_off
else
    skip "watchcat" "the image has no watchcat"
fi
if r '[ -x /usr/libexec/a5v4-wan-watch ]'; then
    check "WAN watch at idle: waits without polling when WAN is not on a switch" t_ww_idle
    info "memory of a5v4-wan-watch asleep: $(ww_daemon_mem)(private/resident)"
else
    skip "WAN watch at idle" "the image has no a5v4-wan-watch"
fi

section "LAN services"
check "DHCP lease on the LAN" t_lan_dhcp
if r 'uci -q get dhcp.lan.dhcp_option' | grep -qE '(^|[[:space:]])(tag:[^,]*,)*(42|option:ntp-server),'; then
    check "DHCP option 42: a client that asks for NTP gets the router" t_lan_ntp_dhcp
else
    skip "DHCP option 42: a client that asks for NTP gets the router" "dhcp.lan.dhcp_option of this image announces no NTP server"
fi
check "DNS: the router's name" t_dns_router_name
check "DNS: the name of a DHCP client" t_dns_dhcp_client
if r '[ -x /etc/init.d/https-dns-proxy ]'; then
    check "DoH: https-dns-proxy runs over HTTP/2, dnsmasq asks only it, no forced DNS" t_doh_setup
    info "memory of https-dns-proxy: $(r 'for p in $(pidof https-dns-proxy); do
        printf "%s/%s kB; " "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
    done') (private/resident per instance)"
    if [ "$INTERNET" = 1 ]; then
        section "Internet (--internet)"
        if [ -n "$INET_FAIL" ]; then
            skip "internet checks" "$INET_FAIL"
        elif ! nsx wan curl -fsS --max-time 30 -o /dev/null https://1.1.1.1/ >/dev/null 2>&1; then
            skip "internet checks" "the WAN side cannot reach the internet"
        else
            check "the router reaches a public address over HTTPS" t_inet_router_https
            check "a LAN client reaches https://example.com through the router" t_inet_lan_https
            check "isolation: the gateway and private networks stay unreachable, counters rise" t_inet_isolation
            check "DoH: real names resolve through the router" t_inet_doh_names
            check "DoH: https-dns-proxy reports no errors" t_inet_doh_log
            check "DoH: no name of the LAN leaves the WAN in clear" t_inet_doh_capture
            check "NTP: the clock is right within 180 s after a 1 h setback" t_inet_ntp
            if inet_28d_applies; then
                check "a clock 28 days behind at boot: names and the time recover" t_inet_clock_28d
            else
                skip "a clock 28 days behind at boot: names and the time recover" "$INET_28D_WHY"
            fi
            INET_FWU_TAG=""
            INET_FWU_REPO="$(r "sed -n \"s/^REPO='\(.*\)'$/\1/p\" /rom/etc/a5v4_release" | head -n 1)"
            [ -n "$INET_FWU_REPO" ] || INET_FWU_REPO="Dreyk007/openwrt-archer-a5v4-c50v4"
            if [ -n "$INET_FWU_REPO" ]; then
                INET_FWU_TAG="$(curl -fsSL --max-time 30 "https://github.com/$INET_FWU_REPO/releases/latest/download/release.json" 2>/dev/null |
                    python3 -c 'import json, sys
print(json.load(sys.stdin)["tag"])' 2>/dev/null)" || INET_FWU_TAG=""
            fi
            if [ -n "$INET_FWU_TAG" ]; then
                check "the update check names the latest real release" t_inet_fwupdate
            else
                skip "the update check names the latest real release" "the container cannot fetch the real release.json"
            fi
            if [ -s "$W/inet-notes.txt" ]; then
                while IFS= read -r l; do info "$l"; done < "$W/inet-notes.txt"
            fi
        fi
    fi
    # The bench has no internet, so DoH cannot answer: the checks that need DNS of the internet
    # (and NTP) run with DoH turned off
    check "DoH off: dnsmasq back on the WAN's DNS, no proxy address left" t_doh_off
else
    skip "DoH" "the image has no https-dns-proxy"
fi
check "DNS of the internet through the router" t_dns
if [ "$(r 'uci -q get system.ntp.enable_server' || true)" = 1 ]; then
    check "NTP server answers" t_ntp_server
else
    skip "NTP server answers" "system.ntp.enable_server is off in this image"
fi
LUCI_START=$(date +%s%N)
check "LuCI page" t_luci_page
info "LuCI page load: $(( ($(date +%s%N) - LUCI_START) / 1000000 )) ms (TCG)"
check "LuCI login (ubus session)" t_luci_login
check "LuCI rpc call (system board)" t_luci_rpc
if r 'ls /usr/lib/lua/luci/i18n/base.ru.lmo' >/dev/null 2>&1; then
    check "LuCI in Russian" t_luci_ru
else
    skip "LuCI in Russian" "the image has no Russian translation"
fi

section "WAN, firewall, routing"
check "WAN address over DHCP" t_wan_dhcp
check "fw4 table inet fw4" t_fw4_inet
check "NAT to the internet host" t_nat
check "the router reaches and resolves the internet" t_router_internet
check "SSH and LuCI closed on the WAN" t_wan_closed
if r '[ -f /rom/etc/uci-defaults/99-a5v4-defaults ]'; then
    check "WAN: closed ports silent, ping answered" t_wan_stealth
else
    skip "WAN: closed ports silent" "the image has no 99-a5v4-defaults"
fi
reject_rule add
check "reject: TCP reset from the WAN zone" t_reject_tcp
check "reject: ICMP port unreachable from the WAN zone" t_reject_udp
reject_rule delete
if [ "$IPV6_KERNEL" = yes ]; then
    check "IPv6 in the LAN: a ULA by SLAAC, ping to the router" t_ipv6_lan
    check "IPv6 on the WAN (odhcp6c) and in the firewall" t_ipv6_wan_fw
else
    check "no IPv6 settings (wan6, ula_prefix, ip6assign)" t_no_ipv6_config
fi
offload_run "flow offloading ([OFFLOAD] in conntrack)" dhcp

section "Firmware updates"
if ! r '[ -x /usr/libexec/fwupdate ]'; then
    skip "firmware updates" "the image has no luci-app-fwupdate"
else
    # the checker stops for the tests, so that its own checks do not run in between
    r '/etc/init.d/fwupdate stop' >/dev/null
    wait_for 120 fwu_idle || true
    check "firmware version without a release: as built ($(board_desc))" t_relname_local
    r "rm -rf /tmp/fwupdate; printf \"RELEASE='v25.12.5-a5v4-r1'\\nREPO=''\\nCOMMIT='bench'\\n\" > /etc/a5v4_release" >/dev/null
    check "firmware version with a release: the release after the version" t_relname_release
    check "firmware version: the release only once after a second run" t_relname_once
    info "firmware version with the release: $(board_desc)"
    mkdir -p "$FWU_SRV"
    fwu_prev_fixture
    fwu_play_prev
    check "menu: top-level Archer A5 / C50 v4 with Build updates, system path as alias" t_fwu_menu_alias
    check "page title: build name and its Russian translation" t_fwu_page_title
    check "without packages: no packages files or commands, feature off" t_fwu_no_packages
    fwu_release "$FWU_TAG" "$FWU_SRV/release.json"
    if fwu_serve; then
        check "update check: the newer releases with their changes and method (reset)" t_fwu_check
        check "update status of the Overview notice (LuCI session rpc)" t_fwu_notice
        check "support link of the build while release.json names none: $FWU_SUPPORT (LuCI rpc)" t_fwu_support_build
        check "support link of release.json replaces the build's" t_fwu_support_link
        check "an empty support link of release.json hides the line" t_fwu_support_empty
        check "an http or javascript: support link is dropped, the build's shows again" t_fwu_support_dropped
        check "support line of the update page and its Russian translation" t_fwu_support_page
        fwu_release "$FWU_TAG" "$FWU_SRV/release.json"
        r '/usr/libexec/fwupdate check' >/dev/null 2>&1
        check "download: size and SHA256 match, sysupgrade of malta refuses the image" t_fwu_download_malta
        info "sysupgrade -T of malta: $(r 'jsonfilter -i /tmp/fwupdate/download.json -e @.detail')"
        check "download: ready with a platform check that accepts it; mem test filled dl.mem; discard frees it" t_fwu_download_ready
        info "memory (kB) before the download of $(( $(stat -c %s "$FWU_IMG") / 1024 )) KiB: $(tr -d '\n' < "$W/fwu-mem.txt" 2>/dev/null)"
        check "download progress: checking, downloading, verifying, ready as the page polls it" t_fwu_progress
        check "download: start, busy, cancel, start again to ready and reuse" t_fwu_start_cancel
        check "download: a wrong SHA256 is refused and nothing is kept" t_fwu_bad_checksum
        check "download: refused without MemAvailable for the image and the margin" t_fwu_no_memory
        check "memory wait of an update: cancel ends as cancelled at once, nothing written after" t_fwu_memcancel_update
        check "rollback list: release.json rollback_min r6 ends at r6" t_fwu_rb_list_with
        check "rollback list: without rollback_min the build's r1 counts" t_fwu_rb_list_without
        check "rollback list: a foreign rollback_min is ignored, the build's r1 counts" t_fwu_rb_list_foreign
        check "memory wait of a rollback: cancel ends as cancelled at once, nothing written after" t_fwu_memcancel_rollback
        check "rollback: download ready (mem test), install reaches stubbed sysupgrade with the image" t_fwu_rb_ready_install
        check "update check without the server: no connection, the last result kept" t_fwu_no_connection
    else
        check "update test server on the internet host" false
    fi
    check "switch off: uci, no daemon, status off, other methods off, CLI refuses and logs" t_fwu_switch_off
    check "switch on: options on, daemon runs, check reaches the server" t_fwu_switch_on
    if self_prepare_host; then
        check "no keys in the image: a signed package is not fetched or run, check succeeds" t_fwu_no_key
        self_install_key || true
        check "a newer signed package becomes active and its code runs" t_fwu_self_taken
        check "a package with a wrong signature is refused" t_fwu_self_wrong_sig
        check "a package that crashes in check falls back to the built-in code; the bad mark survives a reboot" t_fwu_self_crash_fallback
        check "after a reboot without a connection the cached package is checked and active again" t_fwu_self_cache_reboot
    else
        check "the bench's test updater packages build" false
    fi
    fwu_cleanup
    sleep 3
    check "update checker runs again" t_fwu_idle
    info "memory of the update checker asleep: $(fwu_daemon_mem)(private/resident)"
    info "memory of rpcd: $(fwu_rpcd_mem)(private/resident)"
fi

section "PPPoE"
if [ "$PPPOE_OK" = 1 ]; then
    wan_pppoe
    check "PPPoE session up (10.64.0.x)" t_pppoe_up
    check "NAT over PPPoE" t_nat_settled
    offload_run "flow offloading over PPPoE" pppoe
    wan_dhcp
    wait_for 60 t_wan_dhcp || true
else
    skip "PPPoE" "no pppoe-server on the WAN side ($(tr '\n' ' ' < "$W/pppoe-server.log" 2>/dev/null))"
fi

section "L2TP"
if ! has xl2tpd; then
    skip "L2TP" "the image has no xl2tpd"
elif [ "$L2TP_OK" != 1 ]; then
    check "L2TP LNS on the bench host" false
else
    check "L2TP idle: no xl2tpd process and no l2tp modules at boot" t_l2tp_idle
    info "memory at L2TP idle: $(r "grep -E 'MemAvailable' /proc/meminfo" | tr -s ' ')"
    l2tp_uci_add reload
    check "L2TP up (10.65.0.x, kernel modules, kernel support log, ping 10.65.0.1)" t_l2tp_up
    info "memory of xl2tpd: $(r 'for p in $(pidof xl2tpd); do
        printf "%s/%s kB; " "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
    done') (private/resident)"
    info "memory with L2TP up: $(r "grep -E 'MemAvailable' /proc/meminfo" | tr -s ' ')"
    check "L2TP down: address gone after ifdown l2tp" t_l2tp_down
    l2tp_uci_del
fi

section "WAN link watch"
if ! r '[ -x /usr/libexec/a5v4-wan-watch ]'; then
    skip "WAN link watch" "the image has no a5v4-wan-watch"
else
    # First with a 10 s interval, where the 5 s down confirmation is active
    r "echo '0 up' > $WW_LINK
       uci set a5v4.network=network
       uci set a5v4.network.wan_watch_link_file=$WW_LINK
       uci set a5v4.network.wan_watch_interval=10
       uci commit a5v4
       /etc/init.d/a5v4-wan-watch reload" >/dev/null
    sleep 2
    check "WAN watch (10 s, 5 s confirm): 3 s short drops do not restart" t_ww_confirm_short
    check "WAN watch (10 s, 5 s confirm): drop over two polls restarts once" t_ww_confirm_long
    info "WAN watch 10 s log: $(r 'logread -e a5v4-wan-watch' | tail -n 1)"
    # Switch to a 3 s interval for the remaining checks
    r "uci set a5v4.network.wan_watch_interval=3
       uci commit a5v4
       /etc/init.d/a5v4-wan-watch reload" >/dev/null
    sleep 2
    check "WAN watch: no restart over several polls while link is up" t_ww_steady
    check "WAN watch: recovers DHCP lease after link down and up, restarts wan6" t_ww_dhcp_recover
    info "WAN watch log: $(r 'logread -e a5v4-wan-watch' | tail -n 1)"
    check "WAN watch off: no daemon runs" t_ww_off
    check "WAN watch control (service off): stale DHCP lease stays" t_ww_control
    # Restore service on and WAN back to 192.0.2.1xx
    r 'uci -q delete a5v4.network.wan_watch; uci commit a5v4; /etc/init.d/a5v4-wan-watch reload; ifup wan' >/dev/null
    wait_for 60 t_wan_dhcp || true
    if [ "$PPPOE_OK" = 1 ]; then
        check "WAN watch: PPPoE session comes back after link flap" t_ww_pppoe
        wan_dhcp
        wait_for 60 t_wan_dhcp || true
    else
        skip "WAN watch PPPoE" "no pppoe-server on the WAN side"
    fi
    if has xl2tpd && [ "$L2TP_OK" = 1 ]; then
        check "WAN watch: L2TP over DHCP WAN comes back after link flap" t_ww_l2tp
        wan_dnsmasq_start 192.0.2.100 192.0.2.150
        r 'ifup wan' >/dev/null
        l2tp_uci_del
    else
        skip "WAN watch L2TP" "no xl2tpd or LNS"
        wan_dnsmasq_start 192.0.2.100 192.0.2.150
    fi
    # Remove test-only options and ensure WAN is back on 192.0.2.1xx
    r "uci -q delete a5v4.network.wan_watch_link_file
       uci -q delete a5v4.network.wan_watch_interval
       uci -q delete a5v4.network.wan_watch
       uci commit a5v4
       rm -f $WW_LINK
       /etc/init.d/a5v4-wan-watch reload" >/dev/null
    t_wan_dhcp || { r 'ifup wan' >/dev/null; wait_for 60 t_wan_dhcp || true; }
    sleep 2
    check "WAN watch restored to idle without test link source" t_ww_idle
fi

section "WireGuard"
if ! has wg; then
    skip "WireGuard" "the image has no wireguard-tools"
elif ! nsx wan ip link add wg0 type wireguard 2>/dev/null; then
    skip "WireGuard" "the kernel of the bench host has no WireGuard"
else
    check "WireGuard module not loaded before a tunnel" t_wg_mod_absent
    WG_SRV_KEY="$(wg genkey)"
    WG_RTR_KEY="$(wg genkey)"
    printf '%s\n' "$WG_SRV_KEY" > "$W/wg-server.key"
    nsx wan wg set wg0 listen-port 51820 private-key "$W/wg-server.key" \
        peer "$(printf '%s' "$WG_RTR_KEY" | wg pubkey)" allowed-ips 10.99.0.2/32,192.168.1.0/24
    nsx wan ip addr add 10.99.0.1/24 dev wg0
    nsx wan ip link set wg0 up
    nsx wan ip route add 192.168.1.0/24 dev wg0
    r "uci set network.wg0=interface; uci set network.wg0.proto=wireguard
       uci set network.wg0.private_key='$WG_RTR_KEY'; uci add_list network.wg0.addresses=10.99.0.2/24
       uci set network.wgsrv=wireguard_wg0; uci set network.wgsrv.public_key='$(printf '%s' "$WG_SRV_KEY" | wg pubkey)'
       uci set network.wgsrv.endpoint_host=192.0.2.1; uci set network.wgsrv.endpoint_port=51820
       uci add_list network.wgsrv.allowed_ips=10.99.0.0/24; uci set network.wgsrv.route_allowed_ips=1
       uci set network.wgsrv.persistent_keepalive=5
       uci add_list firewall.@zone[0].network=wg0
       uci commit; /etc/init.d/network reload" >/dev/null
    # fw4 only knows the device of an interface that is up
    wait_for 60 wg_up || true
    r 'fw4 -q reload' >/dev/null
    check "WireGuard handshake" t_wg_handshake
    check "SSH to the router's LAN address through the tunnel" t_wg_ssh
    check "WireGuard module loaded with the tunnel" t_wg_mod_loaded
    if [ "$NETDEF" = yes ]; then
        check "GRO off on wg0" t_gro_off_wg
    fi
fi

section "AmneziaWG"
if ! has awg; then
    skip "AmneziaWG" "the image has no amneziawg-tools"
elif [ -z "${WG_RTR_KEY:-}" ]; then
    skip "AmneziaWG" "no WireGuard peer on the WAN side"
else
    check "AmneziaWG module not loaded before a tunnel" t_awg_mod_absent
    # Without obfuscation AmneziaWG speaks WireGuard: the tunnel of the WireGuard test, with the same
    # key, through awg0 to the WireGuard server on the WAN side (its peer added again, so that the
    # handshake is a new one)
    WG_RTR_PUB="$(printf '%s' "$WG_RTR_KEY" | wg pubkey)"
    nsx wan wg set wg0 peer "$WG_RTR_PUB" remove
    nsx wan wg set wg0 peer "$WG_RTR_PUB" allowed-ips 10.99.0.2/32,192.168.1.0/24
    r "uci -q delete network.wg0; uci -q delete network.wgsrv; uci -q del_list firewall.@zone[0].network=wg0
       uci set network.awg0=interface; uci set network.awg0.proto=amneziawg
       uci set network.awg0.private_key='$WG_RTR_KEY'; uci add_list network.awg0.addresses=10.99.0.2/24
       uci set network.awgsrv=amneziawg_awg0; uci set network.awgsrv.public_key='$(printf '%s' "$WG_SRV_KEY" | wg pubkey)'
       uci set network.awgsrv.endpoint_host=192.0.2.1; uci set network.awgsrv.endpoint_port=51820
       uci add_list network.awgsrv.allowed_ips=10.99.0.0/24; uci set network.awgsrv.route_allowed_ips=1
       uci set network.awgsrv.persistent_keepalive=5
       uci add_list firewall.@zone[0].network=awg0
       uci commit; /etc/init.d/network reload" >/dev/null
    awg_up() { r 'ubus call network.interface.awg0 status' | grep -q '"up": true'; }
    wait_for 60 awg_up || true
    r 'fw4 -q reload' >/dev/null
    check "AmneziaWG without obfuscation: handshake with WireGuard" t_wg_handshake
    check "SSH to the router's LAN address through AmneziaWG" t_wg_ssh
    check "AmneziaWG module loaded with the tunnel" t_awg_mod_loaded
    # With obfuscation: junk packets, padded handshakes and own message types on both sides
    K1="$(wg genkey)"; K2="$(wg genkey)"
    obf="uci set network.\$i.awg_jc=4; uci set network.\$i.awg_jmin=8; uci set network.\$i.awg_jmax=80
         uci set network.\$i.awg_s1=15; uci set network.\$i.awg_s2=30; uci set network.\$i.awg_h1=1234567
         uci set network.\$i.awg_h2=2345678; uci set network.\$i.awg_h3=3456789; uci set network.\$i.awg_h4=4567890"
    r "for i in awg1 awg2; do uci set network.\$i=interface; uci set network.\$i.proto=amneziawg; $obf; done
       uci set network.awg1.private_key='$K1'; uci set network.awg1.listen_port=51821
       uci add_list network.awg1.addresses=10.98.0.1/32
       uci set network.awg1p=amneziawg_awg1; uci set network.awg1p.public_key='$(printf '%s' "$K2" | wg pubkey)'
       uci add_list network.awg1p.allowed_ips=10.98.0.2/32
       uci set network.awg2.private_key='$K2'; uci add_list network.awg2.addresses=10.98.0.2/32
       uci set network.awg2p=amneziawg_awg2; uci set network.awg2p.public_key='$(printf '%s' "$K1" | wg pubkey)'
       uci set network.awg2p.endpoint_host=127.0.0.1; uci set network.awg2p.endpoint_port=51821
       uci add_list network.awg2p.allowed_ips=10.98.0.1/32; uci set network.awg2p.persistent_keepalive=5
       uci commit network; /etc/init.d/network reload" >/dev/null
    check "AmneziaWG with obfuscation: handshake between two interfaces" t_awg_obfuscated
fi

section "Multicast from the WAN (IPTV)"
if ! has igmpproxy; then
    mc_send 25
    if [ "$SOURCE" = local ]; then
        check "no multicast routing in the kernel" t_no_mroute
    fi
    check "no multicast from the WAN reaches the LAN" t_no_mc_lan
    wait "$MC_PID" || true
else
    mc_send 95
    check "IPTV off by default: no multicast from the WAN" t_iptv_default_off
    check "multicast from the WAN reaches the LAN (igmpproxy)" t_iptv_igmpproxy
    check "no multicast from the WAN without igmpproxy" t_iptv_blocked
    if has udpxy; then
        check "udpxy serves the stream over HTTP" t_iptv_udpxy
    else
        skip "udpxy" "the image has no udpxy"
    fi
    wait "$MC_PID" || true
fi

section "Wi-Fi (mac80211_hwsim)"
SAE="$(r '/usr/sbin/hostapd -vsae >/dev/null 2>&1 && echo yes || echo no')"
info "WPA3 (SAE) in hostapd: $SAE"
info "memory of wpad: $(r 'for p in $(pgrep -f "^/usr/sbin/(hostapd|wpa_supplicant) "); do
    printf "%s %s/%s kB; " "$(tr "\0" " " < /proc/$p/cmdline | cut -d" " -f1 | sed "s|.*/||")" \
        "$(sed -n "s/^RssAnon:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)" "$(sed -n "s/^VmRSS:[[:space:]]*\([0-9]*\).*/\1/p" /proc/$p/status)"
done') (private/resident)"
check "Wi-Fi radios" t_radios
if r '[ -x /etc/init.d/travelmate ]'; then
    check "travelmate wizard: uplink in the WAN zone, no IPv6 uplink without IPv6" t_trm_wizard
else
    skip "travelmate wizard" "the image has no travelmate"
fi
WIFI_DEFAULTS=no
if r 'grep -q "^radio_en=y" /rom/etc/uci-defaults/77_wireless' 2>/dev/null; then
    WIFI_DEFAULTS=yes
    wifi_stock_prepare || true
    check "Wi-Fi first boot: the networks stay as wifi config made them (hwsim radios on 6 GHz)" t_wifi_first_boot
    check "Wi-Fi without a config: the script runs wifi config and creates the stock networks (6 GHz, owe, off)" t_wifi_creates_stock
    check "Wi-Fi kept: an open network keeps its name, channel, width, country and encryption" t_wifi_kept_open
    check "Wi-Fi kept: an OWE network keeps its settings" t_wifi_kept_owe
    check "Wi-Fi kept: a WPA-Enterprise network keeps its settings" t_wifi_kept_enterprise
    check "Wi-Fi kept: a network under another name stays as it is on a radio that is off" t_wifi_kept_wifinet
    check "Wi-Fi kept: an untouched OpenWrt network stays off and identical while /sysupgrade.tgz exists" t_wifi_kept_untouched_archive
    check "Wi-Fi defaults with the bands of the router (2.4 GHz WPA2, 5 GHz WPA2/WPA3)" t_wifi_defaults_router_bands
else
    skip "Wi-Fi defaults and kept settings" "the image does not set them"
fi
r "uci set wireless.radio0.disabled=0; uci set wireless.radio1.disabled=0
   for radio in radio0 radio1; do
       uci set wireless.\$radio.band=2g; uci set wireless.\$radio.channel=1; uci set wireless.\$radio.htmode=HT20
       # hostapd refuses the world domain 00 of hwsim with 802.11d; PA is the default of this build
       uci set wireless.\$radio.country=PA
   done
   uci set wireless.default_radio0.disabled=0; uci set wireless.default_radio1.disabled=0
   uci set wireless.default_radio0.mode=ap; uci set wireless.default_radio0.ssid=bench-ap
   uci set wireless.default_radio0.encryption=psk2; uci set wireless.default_radio0.key=bench-pass-1
   uci set wireless.default_radio1.mode=sta; uci set wireless.default_radio1.ssid=bench-ap
   uci set wireless.default_radio1.encryption=psk2; uci set wireless.default_radio1.key=bench-pass-1
   uci set wireless.default_radio1.network=wwan
   uci set network.wwan=interface; uci set network.wwan.proto=none
   uci commit; /etc/init.d/network reload" >/dev/null
check "WPA2 client associates with the access point" t_wifi_wpa2
if [ "$NETDEF" = yes ]; then
    check "GRO off on the Wi-Fi access point and client" t_gro_off_wifi
fi
if [ "$SAE" = yes ]; then
    check "WPA2 client associates with a WPA2/WPA3 access point" t_wifi_assoc sae-mixed psk2
    check "WPA3 client associates with a WPA2/WPA3 access point" t_wifi_assoc sae-mixed sae
    if [ "$NETDEF" = yes ]; then
        check "GRO off on the Wi-Fi interfaces after wifi down and up" t_gro_off_wifi
    fi
else
    skip "WPA3" "hostapd of the image has no SAE"
fi

# --- Wi-Fi ACS (mac80211_hwsim): automatic channel selection and acs_scan_duration
# Measure ACS start -> AP-ENABLED in ms via /proc/uptime while logread -f follows hostapd.
acs_ap_gone() { ! r 'iw dev phy0-ap0 info >/dev/null 2>&1'; }
acs_ap_done() { r 'grep -q "AP-ENABLED" /tmp/acs-lr.log 2>/dev/null'; }
acs_run() {
    local chan="$1" scans="$2" dur="$3"
    r "uci set wireless.radio1.disabled=1
       uci set wireless.radio0.channel='$chan'
       uci -q delete wireless.radio0.channels
       uci add_list wireless.radio0.channels='1-11'
       uci -q delete wireless.radio0.hostapd_options
       [ -n '$scans' ] && uci add_list wireless.radio0.hostapd_options='acs_num_scans=$scans'
       [ -n '$dur' ] && uci add_list wireless.radio0.hostapd_options='acs_scan_duration=$dur'
       uci commit wireless
       wifi down radio0" >/dev/null
    wait_for 30 acs_ap_gone || true
    r "rm -f /tmp/acs-lr.log /tmp/acs-ms /tmp/acs-lr.pid
       sh -c 'echo \$\$ > /tmp/acs-lr.pid; exec logread -f' | {
           t0=''
           while IFS= read -r line; do
               printf '%s\n' \"\$line\" >> /tmp/acs-lr.log
               case \"\$line\" in
                   *'ACS: Automatic channel selection started'*|*'ACS-STARTED'*)
                       [ -n \"\$t0\" ] || read -r t0 _ < /proc/uptime ;;
                   *'AP-ENABLED'*)
                       read -r t1 _ < /proc/uptime
                       [ -n \"\$t0\" ] && awk -v a=\"\$t0\" -v b=\"\$t1\" 'BEGIN{printf \"%.0f\n\", (b-a)*1000}' > /tmp/acs-ms
                       ;;
               esac
           done
       } >/dev/null 2>&1 &
       sleep 1
       wifi up radio0" >/dev/null
    wait_for 60 acs_ap_done
    local rc=$?
    sleep 1
    r 'kill "$(cat /tmp/acs-lr.pid 2>/dev/null)" 2>/dev/null || true; rm -f /tmp/acs-lr.pid' >/dev/null
    return "$rc"
}
acs_log_clean() {
    ! r 'grep -iE "unknown configuration item|invalid acs_|Line [0-9]+:.*(invalid|error)|ACS: Failed|ACS-FAILED" /tmp/acs-lr.log'
}
acs_survey_dump() {
    r 'iw dev phy0-ap0 survey dump'
}
ACS_BASE_MS=""
ACS_DUR0_MS=""
ACS_DUR300_MS=""
t_acs_base() {
    local ms ch surv
    acs_run auto 1 "" || return 1
    acs_log_clean || return 1
    r 'grep -q "ACS-COMPLETED" /tmp/acs-lr.log' || { r 'cat /tmp/acs-lr.log'; return 1; }
    ms="$(r 'cat /tmp/acs-ms 2>/dev/null' | tr -d '\r\n')"
    [ -n "$ms" ] || { echo "missing ACS duration"; r 'cat /tmp/acs-lr.log'; return 1; }
    ch="$(r "iw dev phy0-ap0 info" | sed -n 's/.*channel \([0-9]*\).*/\1/p')"
    [ -n "$ch" ] && [ "$ch" -ge 1 ] && [ "$ch" -le 11 ] || { echo "unexpected channel: $ch"; return 1; }
    surv="$(acs_survey_dump | grep -E 'frequency:|channel active time:|channel busy time:|noise:' | head -12 | tr '\n' ' ')"
    printf '%s\n' "$ms" > "$W/acs-base-ms"
    printf '%s\n' "$ch" > "$W/acs-base-ch"
    printf '%s\n' "$surv" > "$W/acs-base-surv"
}
t_acs_dur0() {
    local ms base_ms
    acs_run auto 1 0 || return 1
    acs_log_clean || return 1
    r 'grep -q "ACS-COMPLETED" /tmp/acs-lr.log' || return 1
    ms="$(r 'cat /tmp/acs-ms 2>/dev/null' | tr -d '\r\n')"
    [ -n "$ms" ] || { echo "missing ACS duration"; return 1; }
    base_ms="$(cat "$W/acs-base-ms")"
    [ "$ms" -lt $((base_ms + 1000)) ] && [ "$base_ms" -lt $((ms + 1000)) ] || {
        echo "acs_scan_duration=0 ($ms ms) differed from default ($base_ms ms) by >= 1000 ms"
        return 1
    }
    printf '%s\n' "$ms" > "$W/acs-dur0-ms"
}
t_acs_dur300() {
    local ms base_ms dur0_ms surv
    acs_run auto 1 300 || return 1
    acs_log_clean || return 1
    r 'grep -q "ACS-COMPLETED" /tmp/acs-lr.log' || return 1
    ms="$(r 'cat /tmp/acs-ms 2>/dev/null' | tr -d '\r\n')"
    [ -n "$ms" ] || { echo "missing ACS duration"; return 1; }
    base_ms="$(cat "$W/acs-base-ms")"
    dur0_ms="$(cat "$W/acs-dur0-ms")"
    # 11 channels * (300 - 110) ms = ~2090 ms extra; allow a wide margin on TCG
    [ "$ms" -ge $((base_ms + 1000)) ] && [ "$ms" -ge $((dur0_ms + 1000)) ] || {
        echo "acs_scan_duration=300 ($ms ms) did not exceed baseline ($base_ms / $dur0_ms ms) by >= 1000 ms"
        return 1
    }
    surv="$(acs_survey_dump | grep -E 'frequency:|channel active time:|channel busy time:|noise:' | head -12 | tr '\n' ' ')"
    printf '%s\n' "$ms" > "$W/acs-dur300-ms"
    printf '%s\n' "$surv" > "$W/acs-dur300-surv"
}
t_acs_fixed_chan() {
    local info conf
    acs_run 1 1 300 || return 1
    acs_log_clean || return 1
    ! r 'grep -qE "ACS-STARTED|ACS-COMPLETED" /tmp/acs-lr.log' || { echo "ACS ran on fixed channel"; return 1; }
    conf="$(r 'cat /var/run/hostapd-phy0.conf')"
    echo "$conf" | grep -q '^channel=1$' || { echo "$conf"; return 1; }
    echo "$conf" | grep -q '^chanlist=1-11$' || { echo "$conf"; return 1; }
    echo "$conf" | grep -q '^acs_num_scans=1$' || { echo "$conf"; return 1; }
    info="$(r 'iw dev phy0-ap0 info')"
    echo "$info" | grep -q 'channel 1 (2412 MHz)' || { echo "$info"; return 1; }
    echo "$info" | grep -q 'width: 20 MHz' || { echo "$info"; return 1; }
}
t_acs_preset_hostapd_conf() {
    local conf conf5 cnt avail
    r "uci set wireless.radio1.disabled=1
       uci set wireless.radio0.band=2g; uci set wireless.radio0.channel=auto; uci set wireless.radio0.htmode=HT20
       uci -q delete wireless.radio0.channels; uci add_list wireless.radio0.channels='1-11'
       uci set wireless.radio0.acs_chan_bias='1:0.6 6:0.6 11:0.6'
       uci -q delete wireless.radio0.hostapd_options; uci add_list wireless.radio0.hostapd_options='acs_num_scans=2'
       uci commit wireless; wifi down radio0" >/dev/null
    wait_for 30 acs_ap_gone || true
    r "rm -f /tmp/acs-lr.log /tmp/acs-ms /tmp/acs-lr.pid
       sh -c 'echo \$\$ > /tmp/acs-lr.pid; exec logread -f' > /tmp/acs-lr.log 2>&1 &
       sleep 1; wifi up radio0" >/dev/null
    wait_for 60 acs_ap_done || { r 'kill $(cat /tmp/acs-lr.pid 2>/dev/null) 2>/dev/null || true'; return 1; }
    r 'kill $(cat /tmp/acs-lr.pid 2>/dev/null) 2>/dev/null || true; rm -f /tmp/acs-lr.pid' >/dev/null
    conf="$(r 'cat /var/run/hostapd-phy0.conf')"
    echo "$conf" | grep -q '^channel=0$' || { echo "$conf"; return 1; }
    echo "$conf" | grep -q '^chanlist=1-11$' || { echo "$conf"; return 1; }
    echo "$conf" | grep -q '^acs_num_scans=2$' || { echo "$conf"; return 1; }
    echo "$conf" | grep -q '^acs_chan_bias=1:0\.6 6:0\.6 11:0\.6$' || { echo "$conf"; return 1; }

    # 5 GHz presets on PA: min_tx_power=15 + acs_exclude_dfs=1 still scans all enabled PA channels.
    # Use VHT20 so hostapd skips post-ACS HT_SCAN (which resets hwsim survey_data).
    r "uci set wireless.radio0.disabled=1
       uci set wireless.radio1.disabled=0; uci set wireless.radio1.band=5g; uci set wireless.radio1.htmode=VHT20
       uci set wireless.radio1.country=PA; uci set wireless.radio1.channel=auto; uci set wireless.radio1.acs_exclude_dfs=1
       uci -q delete wireless.radio1.channels; uci -q delete wireless.radio1.hostapd_options
       uci add_list wireless.radio1.hostapd_options='acs_num_scans=1'
       uci add_list wireless.radio1.hostapd_options='min_tx_power=15'
       uci set wireless.default_radio1.disabled=0; uci set wireless.default_radio1.mode=ap; uci set wireless.default_radio1.network=lan
       uci set wireless.default_radio1.ssid=pa-acs; uci set wireless.default_radio1.encryption=psk2
       uci set wireless.default_radio1.key=bench-pass-1
       uci commit wireless; wifi down" >/dev/null
    wait_for 30 phy1_gone || true
    r "rm -f /tmp/acs-de.log /tmp/acs-de.pid
       sh -c 'echo \$\$ > /tmp/acs-de.pid; exec logread -f' > /tmp/acs-de.log 2>&1 &
       sleep 1; wifi up radio1" >/dev/null
    wait_for 30 phy1_done || { r 'kill $(cat /tmp/acs-de.pid 2>/dev/null) 2>/dev/null || true; cat /tmp/acs-de.log'; return 1; }
    r 'kill $(cat /tmp/acs-de.pid 2>/dev/null) 2>/dev/null || true; rm -f /tmp/acs-de.pid' >/dev/null
    conf5="$(r 'cat /var/run/hostapd-phy1.conf')"
    echo "$conf5" | grep -q '^acs_exclude_dfs=1$' || { echo "$conf5"; return 1; }
    echo "$conf5" | grep -q '^acs_num_scans=1$' || { echo "$conf5"; return 1; }
    echo "$conf5" | grep -q '^min_tx_power=15$' || { echo "$conf5"; return 1; }
    avail="$(r 'iw phy phy1 info' | grep -E '5[0-9]{3}\.0 MHz' | grep -vc '(disabled)')"
    cnt="$(r 'iw dev phy1-ap0 survey dump' | awk '/frequency:/{f=$2} /channel active time:/{if (f>=5000 && $4+0>0) c++} END{print c+0}')"
    printf '%s/%s\n' "$cnt" "$avail" > "$W/acs-pa-cnt"
    [ "$avail" -ge 24 ] && [ "$cnt" = "$avail" ] || { echo "PA 5 GHz surveyed channels: $cnt != $avail"; return 1; }
}
t_acs_migration() {
    r '
    cp /etc/config/wireless /tmp/w.bak
    cp /etc/config/a5v4 /tmp/a.bak
    uci -q delete a5v4.defaults.acs; uci commit a5v4
    uci set wireless.radio0.band=2g; uci set wireless.radio0.channel=1
    uci -q delete wireless.radio0.channels; uci -q delete wireless.radio0.acs_chan_bias
    uci -q delete wireless.radio0.hostapd_options; uci add_list wireless.radio0.hostapd_options="foo=bar"
    uci set wireless.radio1.band=5g; uci set wireless.radio1.channel=36
    uci -q delete wireless.radio1.acs_exclude_dfs; uci -q delete wireless.radio1.hostapd_options
    uci commit wireless
    sh /rom/etc/uci-defaults/99-a5v4-defaults
    ok=1
    [ "$(uci -q get wireless.radio0.channels)" = "1-11" ] || ok=0
    [ "$(uci -q get wireless.radio0.acs_chan_bias)" = "1:0.6 6:0.6 11:0.6" ] || ok=0
    [ "$(uci -q get wireless.radio0.hostapd_options)" = "foo=bar acs_num_scans=2" ] || ok=0
    [ "$(uci -q get wireless.radio1.acs_exclude_dfs)" = "1" ] || ok=0
    [ "$(uci -q get wireless.radio1.hostapd_options)" = "acs_num_scans=1 min_tx_power=15" ] || ok=0
    [ "$(uci -q get a5v4.defaults.acs)" = "1" ] || ok=0
    # Second run changes nothing
    before="$(uci export wireless)"
    sh /rom/etc/uci-defaults/99-a5v4-defaults
    [ "$before" = "$(uci export wireless)" ] || ok=0
    # User values are preserved even if marker is absent
    uci -q delete a5v4.defaults.acs; uci commit a5v4
    uci -q delete wireless.radio0.channels; uci add_list wireless.radio0.channels="1 6 11"
    uci set wireless.radio0.acs_chan_bias="1:0.5"
    uci -q delete wireless.radio0.hostapd_options; uci add_list wireless.radio0.hostapd_options="acs_num_scans=4"
    uci set wireless.radio1.acs_exclude_dfs="0"
    uci -q delete wireless.radio1.hostapd_options
    uci add_list wireless.radio1.hostapd_options="acs_num_scans=3"
    uci add_list wireless.radio1.hostapd_options="min_tx_power=18"
    uci commit wireless
    sh /rom/etc/uci-defaults/99-a5v4-defaults
    [ "$(uci -q get wireless.radio0.channels)" = "'"'1 6 11'"'" ] || ok=0
    [ "$(uci -q get wireless.radio0.acs_chan_bias)" = "1:0.5" ] || ok=0
    [ "$(uci -q get wireless.radio0.hostapd_options)" = "acs_num_scans=4" ] || ok=0
    [ "$(uci -q get wireless.radio1.acs_exclude_dfs)" = "0" ] || ok=0
    [ "$(uci -q get wireless.radio1.hostapd_options)" = "acs_num_scans=3 min_tx_power=18" ] || ok=0
    cp /tmp/w.bak /etc/config/wireless; cp /tmp/a.bak /etc/config/a5v4
    rm -f /tmp/w.bak /tmp/a.bak
    [ "$ok" = 1 ]
    '
}
t_acs_luci() {
    local cj code js
    cj="$(mktemp)"
    nsx lan curl -s -o /dev/null -c "$cj" -d "luci_username=root&luci_password=" http://192.168.1.1/cgi-bin/luci/
    code="$(nsx lan curl -s -o /dev/null -w '%{http_code}' -b "$cj" http://192.168.1.1/cgi-bin/luci/admin/network/wireless)"
    rm -f "$cj"
    [ "$code" = 200 ] || { echo "wireless page status: $code"; return 1; }
    js="$(nsx lan curl -s --max-time 60 http://192.168.1.1/luci-static/resources/view/network/wireless.js)"
    echo "$js" | grep -q 'acs_exclude_dfs' || { echo "missing acs_exclude_dfs in wireless.js"; return 1; }
    echo "$js" | grep -q 'Include channels 12 and 13 in automatic channel selection' || { echo "missing 12-13 label in wireless.js"; return 1; }
    echo "$js" | grep -q "_('Exclude DFS channels')" || { echo "missing the upstream DFS option in wireless.js"; return 1; }
    echo "$js" | grep -q 'Where all 5 GHz channels are DFS channels, no channel is found then' || { echo "missing all-DFS note in wireless.js"; return 1; }
    ! echo "$js" | grep -q 'Include DFS channels' || { echo "the old inverted DFS checkbox is still in wireless.js"; return 1; }
    r 'grep -q "Исключить DFS-каналы" /usr/lib/lua/luci/i18n/base.ru.lmo && grep -q "Автовыбор включая каналы 12 и 13" /usr/lib/lua/luci/i18n/base.ru.lmo && grep -q "все каналы 5 ГГц — DFS-каналы" /usr/lib/lua/luci/i18n/base.ru.lmo' || {
        echo "missing Russian strings in base.ru.lmo"; return 1
    }
}
phy1_gone() { ! r 'iw dev phy1-ap0 info >/dev/null 2>&1'; }
phy1_done() { r 'grep -q "phy1-ap0: AP-ENABLED" /tmp/acs-de.log 2>/dev/null'; }
t_acs_de_dfs() {
    local ch t0 t1 freqs surveyed_5g ch_vht80
    # Run VHT20 first so post-ACS HT_SCAN does not wipe hwsim survey_data, proving 149-173 stay unvisited
    r "uci set wireless.radio0.disabled=1
       uci set wireless.radio1.disabled=0; uci set wireless.radio1.band=5g; uci set wireless.radio1.htmode=VHT20
       uci set wireless.radio1.country=DE; uci set wireless.radio1.channel=auto; uci set wireless.radio1.acs_exclude_dfs=1
       uci -q delete wireless.radio1.channels; uci -q delete wireless.radio1.hostapd_options
       uci add_list wireless.radio1.hostapd_options=acs_num_scans=1
       uci add_list wireless.radio1.hostapd_options=min_tx_power=15
       uci set wireless.default_radio1.disabled=0; uci set wireless.default_radio1.mode=ap; uci set wireless.default_radio1.network=lan
       uci set wireless.default_radio1.ssid=de-acs; uci set wireless.default_radio1.encryption=psk2
       uci set wireless.default_radio1.key=bench-pass-1
       uci commit wireless; wifi down" >/dev/null
    wait_for 30 phy1_gone || true
    r "rm -f /tmp/acs-de.log /tmp/acs-de.pid
       sh -c 'echo \$\$ > /tmp/acs-de.pid; exec logread -f' > /tmp/acs-de.log 2>&1 &
       sleep 1; wifi up radio1" >/dev/null
    t0="$(date +%s)"
    wait_for 30 phy1_done
    local rc=$?
    t1="$(date +%s)"
    r 'kill $(cat /tmp/acs-de.pid 2>/dev/null) 2>/dev/null || true; rm -f /tmp/acs-de.pid' >/dev/null
    [ "$rc" = 0 ] || { r 'cat /tmp/acs-de.log'; return 1; }
    ch="$(r 'iw dev phy1-ap0 info' | sed -n 's/.*channel \([0-9]*\).*/\1/p')"
    surveyed_5g="$(r 'iw dev phy1-ap0 survey dump' | awk '/frequency:/{f=$2} /channel active time:/{if (f>=5000 && $4+0>0) printf "%s=%s ", f, $4}')"
    freqs="$(r 'iw phy phy1 info' | sed -n '/5180\.0 MHz/,/5870\.0 MHz/p' | grep -E 'MHz \[' | tr '\n' ';')"
    printf '%s\n' "$ch" > "$W/acs-de-ch"
    printf '%s\n' "$((t1 - t0))" > "$W/acs-de-s"
    printf '%s\n' "$freqs" > "$W/acs-de-freqs"
    printf '%s\n' "$surveyed_5g" > "$W/acs-de-surv"
    r 'grep -q "acs_exclude_dfs=1" /var/run/hostapd-phy1.conf && grep -q "min_tx_power=15" /var/run/hostapd-phy1.conf' || return 1
    [ -n "$ch" ] && [ "$ch" -ge 36 ] && [ "$ch" -le 48 ] || { echo "DE ch $ch not in 36-48"; return 1; }
    case "$surveyed_5g" in
        *5745=*|*5765=*|*5785=*|*5805=*|*5825=*|*5845=*|*5855=*|*5860=*|*5865=*)
            echo "DE 149-173 surveyed unexpectedly: $surveyed_5g"; return 1 ;;
    esac
    # Confirm VHT80 also skips DFS CAC and lands in 36-48
    r "uci set wireless.radio1.htmode=VHT80; uci commit wireless; wifi down" >/dev/null
    wait_for 30 phy1_gone || true
    r "rm -f /tmp/acs-de.log /tmp/acs-de.pid
       sh -c 'echo \$\$ > /tmp/acs-de.pid; exec logread -f' > /tmp/acs-de.log 2>&1 &
       sleep 1; wifi up radio1" >/dev/null
    wait_for 30 phy1_done || { r 'kill $(cat /tmp/acs-de.pid 2>/dev/null) 2>/dev/null || true; cat /tmp/acs-de.log'; return 1; }
    r 'kill $(cat /tmp/acs-de.pid 2>/dev/null) 2>/dev/null || true; rm -f /tmp/acs-de.pid' >/dev/null
    ch_vht80="$(r 'iw dev phy1-ap0 info' | sed -n 's/.*channel \([0-9]*\).*/\1/p')"
    [ -n "$ch_vht80" ] && [ "$ch_vht80" -ge 36 ] && [ "$ch_vht80" -le 48 ] || { echo "DE VHT80 ch $ch_vht80 not in 36-48"; return 1; }
}
am_nochan() { r 'grep -q "ACS: No available channels found" /tmp/acs-am.log 2>/dev/null && grep -q "AP-DISABLED" /tmp/acs-am.log 2>/dev/null'; }
am_cac() { r 'grep -q "DFS-CAC-START" /tmp/acs-am2.log 2>/dev/null'; }
t_acs_am_dfs() {
    local nochan cac
    r "uci set wireless.radio0.disabled=1
       uci set wireless.radio1.disabled=0; uci set wireless.radio1.band=5g; uci set wireless.radio1.htmode=VHT80
       uci set wireless.radio1.country=AM; uci set wireless.radio1.channel=auto; uci set wireless.radio1.acs_exclude_dfs=1
       uci -q delete wireless.radio1.channels; uci -q delete wireless.radio1.hostapd_options
       uci add_list wireless.radio1.hostapd_options=acs_num_scans=1
       uci add_list wireless.radio1.hostapd_options=min_tx_power=15
       uci commit wireless; wifi down" >/dev/null
    wait_for 30 phy1_gone || true
    r "rm -f /tmp/acs-am.log /tmp/acs-am.pid
       sh -c 'echo \$\$ > /tmp/acs-am.pid; exec logread -f' > /tmp/acs-am.log 2>&1 &
       sleep 1; wifi up radio1" >/dev/null
    wait_for 20 am_nochan
    local rc1=$?
    r 'kill $(cat /tmp/acs-am.pid 2>/dev/null) 2>/dev/null || true; rm -f /tmp/acs-am.pid' >/dev/null
    [ "$rc1" = 0 ] || { r 'cat /tmp/acs-am.log'; return 1; }
    ! r 'iw dev phy1-ap0 info 2>/dev/null | grep -q channel' || { echo "AM AP came up on a channel despite acs_exclude_dfs=1"; return 1; }
    nochan="$(r 'grep "ACS: No available channels found" /tmp/acs-am.log | head -n 1')"
    printf '%s\n' "$nochan" > "$W/acs-am-nochan"

    # With acs_exclude_dfs=0, ACS enters DFS-CAC-START (skip waiting out the 60 s CAC in hwsim)
    r "uci set wireless.radio1.acs_exclude_dfs=0; uci commit wireless; wifi down" >/dev/null
    wait_for 15 phy1_gone || true
    r "rm -f /tmp/acs-am2.log /tmp/acs-am2.pid
       sh -c 'echo \$\$ > /tmp/acs-am2.pid; exec logread -f' > /tmp/acs-am2.log 2>&1 &
       sleep 1; wifi up radio1" >/dev/null
    wait_for 25 am_cac
    local rc2=$?
    r 'kill $(cat /tmp/acs-am2.pid 2>/dev/null) 2>/dev/null || true; rm -f /tmp/acs-am2.pid' >/dev/null
    [ "$rc2" = 0 ] || { r 'cat /tmp/acs-am2.log'; return 1; }
    cac="$(r 'grep "DFS-CAC-START" /tmp/acs-am2.log | head -n 1')"
    printf '%s\n' "$cac" > "$W/acs-am-cac"
}
t_acs_restore_wifi() {
    r "rm -f /tmp/acs-lr.log /tmp/acs-ms /tmp/acs-lr.pid /tmp/acs-de.log /tmp/acs-de.pid /tmp/acs-am.log /tmp/acs-am.pid /tmp/acs-am2.log /tmp/acs-am2.pid
       uci set wireless.radio0.disabled=0; uci set wireless.radio1.disabled=0
       for radio in radio0 radio1; do
           uci set wireless.\$radio.band=2g; uci set wireless.\$radio.channel=1; uci set wireless.\$radio.htmode=HT20
           uci set wireless.\$radio.country=PA
           uci -q delete wireless.\$radio.channels; uci -q delete wireless.\$radio.acs_chan_bias
           uci -q delete wireless.\$radio.acs_exclude_dfs; uci -q delete wireless.\$radio.hostapd_options
       done
       uci set wireless.default_radio0.mode=ap; uci set wireless.default_radio0.ssid=bench-ap
       uci set wireless.default_radio0.encryption=psk2; uci set wireless.default_radio0.key=bench-pass-1
       uci set wireless.default_radio1.mode=sta; uci set wireless.default_radio1.ssid=bench-ap
       uci set wireless.default_radio1.encryption=psk2; uci set wireless.default_radio1.key=bench-pass-1
       uci set wireless.default_radio1.network=wwan
       uci commit wireless
       wifi down" >/dev/null
    wait_for 30 sta_gone || true
    r 'wifi up' >/dev/null
    t_wifi_wpa2
}
section "Wi-Fi ACS"
if r 'grep -qa acs_scan_duration /usr/sbin/wpad'; then
    check "ACS with channels and acs_num_scans=1 brings AP up (ACS-COMPLETED, no option errors)" t_acs_base
    ACS_BASE_MS="$(cat "$W/acs-base-ms" 2>/dev/null || true)"
    ACS_BASE_CHAN="$(cat "$W/acs-base-ch" 2>/dev/null || true)"
    ACS_BASE_SURVEY="$(cat "$W/acs-base-surv" 2>/dev/null || true)"
    [ -n "$ACS_BASE_MS" ] && info "ACS (1-11, 1 scan, default dwell) -> ch ${ACS_BASE_CHAN:-?}, ACS start to AP-ENABLED: $ACS_BASE_MS ms"
    [ -n "$ACS_BASE_SURVEY" ] && info "hwsim survey (default dwell): $ACS_BASE_SURVEY"
    check "ACS with acs_scan_duration=0 starts as without the option" t_acs_dur0
    ACS_DUR0_MS="$(cat "$W/acs-dur0-ms" 2>/dev/null || true)"
    [ -n "$ACS_DUR0_MS" ] && info "ACS (1-11, 1 scan, acs_scan_duration=0): $ACS_DUR0_MS ms"
    check "ACS with acs_scan_duration=300 increases ACS duration (11 ch * ~190 ms)" t_acs_dur300
    ACS_DUR300_MS="$(cat "$W/acs-dur300-ms" 2>/dev/null || true)"
    ACS_DUR300_SURVEY="$(cat "$W/acs-dur300-surv" 2>/dev/null || true)"
    [ -n "$ACS_DUR300_MS" ] && info "ACS (1-11, 1 scan, acs_scan_duration=300): $ACS_DUR300_MS ms (delta $((ACS_DUR300_MS - ACS_BASE_MS)) ms)"
    [ -n "$ACS_DUR300_SURVEY" ] && info "hwsim survey (acs_scan_duration=300): $ACS_DUR300_SURVEY"
    check "Fixed channel ignores acs_num_scans and acs_scan_duration (channel 1, 20 MHz)" t_acs_fixed_chan
    check "ACS presets write chanlist=1-11, bias, min_tx_power=15 and scan all PA channels" t_acs_preset_hostapd_conf
    PA_CNT="$(cat "$W/acs-pa-cnt" 2>/dev/null || true)"
    [ -n "$PA_CNT" ] && info "PA 5 GHz surveyed channels with min_tx_power=15: $PA_CNT"
    check "99-a5v4-defaults migrates ACS presets once and preserves user options" t_acs_migration
    check "LuCI wireless page and base.ru.lmo have ACS DFS and ch 12-13 options" t_acs_luci
    check "Country DE with acs_exclude_dfs=1 and min_tx_power=15 picks 36-48 and skips 149-173" t_acs_de_dfs
    DE_CH="$(cat "$W/acs-de-ch" 2>/dev/null || true)"
    DE_S="$(cat "$W/acs-de-s" 2>/dev/null || true)"
    DE_SURV="$(cat "$W/acs-de-surv" 2>/dev/null || true)"
    DE_FREQS="$(cat "$W/acs-de-freqs" 2>/dev/null || true)"
    [ -n "$DE_CH" ] && info "DE 5 GHz acs_exclude_dfs=1 min_tx_power=15 landed on ch $DE_CH (${DE_S:-?} s)"
    [ -n "$DE_SURV" ] && info "DE 5 GHz surveyed channels (VHT20): $DE_SURV"
    [ -n "$DE_FREQS" ] && info "DE 5 GHz regdb on hwsim: $DE_FREQS"
    check "Country AM (all DFS): no channels when DFS excluded, CAC starts when DFS enabled" t_acs_am_dfs
    AM_NOCHAN="$(cat "$W/acs-am-nochan" 2>/dev/null || true)"
    AM_CAC="$(cat "$W/acs-am-cac" 2>/dev/null || true)"
    [ -n "$AM_NOCHAN" ] && info "AM (acs_exclude_dfs=1): $AM_NOCHAN"
    [ -n "$AM_CAC" ] && info "AM (acs_exclude_dfs=0, 60 s hwsim CAC wait skipped): $AM_CAC"
    check "Wi-Fi restored to bench configuration and client re-associated" t_acs_restore_wifi
else
    skip "Wi-Fi ACS" "wpad of the image has no acs_scan_duration"
fi

section "Persistence"
check "no kernel Oops, BUG or panic" t_kernel_clean
info "memory after the tests: $(r "grep -E 'MemAvailable' /proc/meminfo" | tr -s ' ')"
r "uci set system.@system[0].hostname=benchrouter; uci commit system; sync" >/dev/null
if [ "$NETDEF" = yes ]; then
    r "s=\$(uci add network device); uci set network.\$s.name='$WANDEV'; uci set network.\$s.gro=1; uci commit network; sync" >/dev/null
fi
if has xl2tpd && [ "$L2TP_OK" = 1 ]; then
    l2tp_uci_add
fi
if [ "$WIFI_DEFAULTS" = yes ]; then
    # Wi-Fi kept over a flash: an own open network on radio0 and the untouched, off network of
    # radio1 (the stock 5 GHz network as mac80211.uc wrote it), the script of the image back in
    # /etc/uci-defaults, and the settings archive made with sysupgrade -b. The boot restores the
    # archive, runs the script, and /etc/init.d/done deletes the archive.
    r 'cat > /etc/config/wireless
       uci set wireless.radio0.channel=6; uci set wireless.radio0.htmode=HT40; uci set wireless.radio0.country=US
       uci set wireless.default_radio0.ssid=qemu-open; uci set wireless.default_radio0.encryption=none; uci -q delete wireless.default_radio0.key; uci set wireless.default_radio0.disabled=0
       uci commit wireless
       cp /rom/etc/uci-defaults/77_wireless /etc/uci-defaults/77_wireless
       rm -f /sysupgrade.tgz /tmp/sysupgrade.tar
       sysupgrade -b /sysupgrade.tgz' < "$W/wifi-stock-2g5g.conf" >/dev/null
    r 'uci export wireless' > "$W/wifi-kept-before.txt"
fi
r 'reboot' >/dev/null 2>&1 || true
ssh_down() { ! r true; }
wait_for 120 ssh_down || true
BOOT2_SECS="$(wait_ssh)"
info "second boot to SSH: $BOOT2_SECS s"
if has xl2tpd && [ "$L2TP_OK" = 1 ]; then
    L2TP_BOOT_T0="$(date +%s)"
    wait_for 90 l2tp_addr >/dev/null 2>&1 || true
    L2TP_BOOT_SECS=$(( $(date +%s) - L2TP_BOOT_T0 ))
    info "L2TP address after reboot: $L2TP_BOOT_SECS s from SSH"
    check "L2TP at boot (10.65.0.x, kernel modules, kernel support log, ping 10.65.0.1)" t_l2tp_up
    l2tp_uci_del
fi
t_persist() { [ "$(r 'uci get system.@system[0].hostname')" = benchrouter ]; }
check "settings survive a reboot (overlay)" t_persist
check "no kernel Oops, BUG or panic after the reboot" t_kernel_clean
if [ "$NETDEF" = yes ]; then
    # the init script runs at every boot
    check "GRO off on eth0 after the reboot" t_gro_off_eth0
    check "threaded NAPI on eth0 after the reboot" t_threaded_napi
    check "a device section with gro 1 turns GRO on ($WANDEV)" t_gro_on_by_section
fi
if [ "$WIFI_DEFAULTS" = yes ]; then
    # /etc/init.d/done runs at S95, after the SSH server (S19): wait for it to delete the archive
    archive_gone() { r '[ ! -e /sysupgrade.tgz ]' && [ -z "$(r 'ls /etc/uci-defaults')" ]; }
    t_wifi_kept_boot() {
        wait_for 60 archive_gone || true
        r 'uci export wireless' > "$W/wifi-kept-after.txt" || return 1
        if ! cmp -s "$W/wifi-kept-before.txt" "$W/wifi-kept-after.txt"; then
            echo "the Wi-Fi settings changed over the boot with /sysupgrade.tgz:"
            diff -u "$W/wifi-kept-before.txt" "$W/wifi-kept-after.txt" | head -n 20
            return 1
        fi
        r '[ ! -e /sysupgrade.tgz ]' || { echo "/sysupgrade.tgz is still there"; return 1; }
        [ -z "$(r 'ls /etc/uci-defaults')" ] || { echo "the first-boot scripts did not finish: $(r 'ls /etc/uci-defaults')"; return 1; }
    }
    t_wifi_defaults_boot() {
        stock_2g5g_ok "$W/wifi-stock-2g5g.conf" || {
            echo "the 2.4/5 GHz stock config is missing, empty or has no 2.4 and 5 GHz radios"
            return 1
        }
        wifi_defaults_radio 0 && wifi_defaults_radio 1 && [ -z "$(r 'ls /etc/uci-defaults')" ]
    }
    check "Wi-Fi kept over a boot with /sysupgrade.tgz: the open and the untouched off network stay, archive and first-boot scripts gone" t_wifi_kept_boot
    # A new installation: the stock config of 2.4 and 5 GHz as it is, without an archive;
    # 77_wireless runs on the next boot and sets the defaults.
    r 'cp /rom/etc/uci-defaults/77_wireless /etc/uci-defaults/77_wireless
       rm -f /sysupgrade.tgz /tmp/sysupgrade.tar' >/dev/null
    r 'cat > /etc/config/wireless
       sync' < "$W/wifi-stock-2g5g.conf" >/dev/null
    r 'reboot' >/dev/null 2>&1 || true
    wait_for 120 ssh_down || true
    BOOT3_SECS="$(wait_ssh)"
    info "third boot to SSH: $BOOT3_SECS s"
    check "Wi-Fi defaults of a new installation after a real boot: 2.4 GHz WPA2, 5 GHz WPA2/WPA3, PA, channel, width, ACS presets" t_wifi_defaults_boot
fi

echo "Failed: $FAILS, skipped: $SKIPS" | tee -a "$RESULTS"

if [ "$SHELL_AFTER" = 1 ]; then
    echo "Shell in the LAN namespace; the router is 192.168.1.1 (ssh root@192.168.1.1). Exit to stop."
    nsx lan bash || true
fi

exit "$FAILS"
