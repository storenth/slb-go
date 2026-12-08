#!/usr/bin/env bash
# Prints the facts needed to qualify a board for SLB and flags obvious problems.
# Usage: scripts/board-info.sh [network-interface]   (Linux only; harmless elsewhere)
set -euo pipefail

if [ "$(uname -s)" != "Linux" ]; then
  echo "board-info: Linux only (running on $(uname -s)); nothing to do."
  exit 0
fi

warn=0
flag() { echo "WARN: $*"; warn=$((warn + 1)); }

iface="${1:-}"
if [ -z "$iface" ]; then
  iface="$( { ip route show default 2>/dev/null || true; } | awk '/default/ {print $5; exit}' || true)"
fi
[ -n "$iface" ] || iface="unknown"
arch="$(uname -m)"
cpus="$(nproc)"
mem_mb="$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo)"
swap_used_kb="$(awk '/SwapTotal/ {t=$2} /SwapFree/ {f=$2} END {print t-f}' /proc/meminfo)"

echo "== system =="
echo "arch:      $arch"
echo "kernel:    $(uname -r)"
echo "os:        $(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-unknown}")"
echo "cpu cores: $cpus"
lscpu 2>/dev/null | grep -E 'Model name|CPU max MHz' || true
echo "ram (MB):  $mem_mb"
echo "governor:  $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo n/a)"

echo "== storage =="
lsblk -d -o NAME,SIZE,TYPE,ROTA,TRAN 2>/dev/null || true

echo "== network ($iface) =="
speed="$(cat "/sys/class/net/$iface/speed" 2>/dev/null || echo unknown)"
echo "link speed (Mb/s): $speed"
dev_path="$(readlink -f "/sys/class/net/$iface/device" 2>/dev/null || true)"
echo "device path: ${dev_path:-n/a}"

echo "== thermal / power =="
for z in /sys/class/thermal/thermal_zone*/temp; do
  [ -r "$z" ] && echo "$z: $(( $(cat "$z") / 1000 )) C"
done
if command -v vcgencmd >/dev/null 2>&1; then
  echo "throttled: $(vcgencmd get_throttled 2>/dev/null || echo n/a)"
fi
dmesg 2>/dev/null | grep -i -E 'under-?voltage|throttl' | tail -n 3 || true

echo "== checks =="
case "$arch" in aarch64|arm64) ;; *) flag "architecture is $arch, SLB targets arm64 (and amd64 for development)";; esac
[ "$cpus" -ge 4 ] || flag "fewer than 4 CPU cores ($cpus)"
[ "$mem_mb" -ge 1900 ] || flag "RAM below 2 GB ($mem_mb MB)"
[ "$speed" = "1000" ] || flag "link speed is '$speed' Mb/s, expected 1000 (check cable, port, negotiation)"
case "$dev_path" in *usb*) flag "network interface sits on USB: re-test carefully, USB NICs often cannot sustain 1 Gb/s";; esac
[ "$swap_used_kb" -eq 0 ] || flag "swap is in use (${swap_used_kb} kB): memory pressure"
for z in /sys/class/thermal/thermal_zone*/temp; do
  [ -r "$z" ] && [ "$(cat "$z")" -ge 80000 ] && flag "temperature at or above 80 C ($z)"
done

if [ "$warn" -eq 0 ]; then
  echo "static checks: OK (still run the throughput qualification in docs/05-performance.md)"
else
  echo "static checks: $warn warning(s)"
fi
