#!/usr/bin/env bash
# =============================================================================
#  isilon-snmp-test.sh  —  SNMP check for Dell EMC Isilon / PowerScale (OneFS)
#  Purpose: before building LogStare Collector (LSC) monitors, prove that each
#  OID answers, what TYPE it returns (Integer / Counter64 / STRING) and what the
#  value means. Read-only: it only sends SNMP GET / WALK requests.
#
#  Usage:
#    ./isilon-snmp-test.sh -h 192.0.2.11 -c 'community'
#    ./isilon-snmp-test.sh -h 192.0.2.11,192.0.2.12,192.0.2.13,192.0.2.14 -c 'community'
#    ./isilon-snmp-test.sh -h 192.0.2.11 -v 3 -u user -l authPriv -a SHA -A 'authpass' -x AES -X 'privpass'
#    (no options = it asks you)
# =============================================================================
set -u
VERSION="1.0"

HOSTS_CSV=""; VER="2c"; COMM=""
V3USER=""; V3LEVEL="authPriv"; V3AUTHP="SHA"; V3AUTHPASS=""; V3PRIVP="AES"; V3PRIVPASS=""
TIMEOUT=3; RETRIES=1; FULLWALK=1

usage() {
cat <<'EOF'
Usage: isilon-snmp-test.sh [options]
  -h HOSTS     Node IP(s), comma separated (use each node's own IP, not only SmartConnect)
  -v 2c|3      SNMP version (default 2c). Capacity OIDs are Counter64 -> v1 cannot read them.
  -c COMM      v2c community (put it in 'single quotes' if it contains $ or !)
  -u USER      v3 user            -l LEVEL  v3 level: noAuthNoPriv|authNoPriv|authPriv (default authPriv)
  -a PROTO     v3 auth MD5|SHA    -A PASS   v3 auth password
  -x PROTO     v3 priv DES|AES    -X PASS   v3 priv password
  -t SEC       timeout per request (default 3)
  -n           skip the full ISILON-MIB walk (faster)
  -H           this help
EOF
}

while getopts "h:v:c:u:l:a:A:x:X:t:nH" o; do
  case "$o" in
    h) HOSTS_CSV="$OPTARG";; v) VER="$OPTARG";; c) COMM="$OPTARG";;
    u) V3USER="$OPTARG";; l) V3LEVEL="$OPTARG";; a) V3AUTHP="$OPTARG";; A) V3AUTHPASS="$OPTARG";;
    x) V3PRIVP="$OPTARG";; X) V3PRIVPASS="$OPTARG";; t) TIMEOUT="$OPTARG";; n) FULLWALK=0;;
    H) usage; exit 0;; *) usage; exit 2;;
  esac
done

# ---------- colours (off when not a terminal) ----------
if [ -t 1 ]; then G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; B=$'\e[1m'; N=$'\e[0m'; else G=; Y=; R=; B=; N=; fi

# ---------- tools ----------
if ! command -v snmpget >/dev/null 2>&1; then
  echo "${R}net-snmp tools are not installed.${N}"
  echo "  RHEL / AlmaLinux / Rocky : sudo dnf install -y net-snmp-utils"
  echo "  Ubuntu / Debian          : sudo apt install -y snmp"
  exit 1
fi

# ---------- ask for anything missing ----------
if [ -z "$HOSTS_CSV" ]; then read -r -p "Isilon node IP(s), comma separated: " HOSTS_CSV; fi
[ -z "$HOSTS_CSV" ] && { echo "No host given."; exit 2; }
if [ "$VER" = "2c" ] && [ -z "$COMM" ]; then read -r -s -p "SNMP v2c community (hidden): " COMM; echo; fi
if [ "$VER" = "3" ]; then
  [ -z "$V3USER" ] && read -r -p "SNMPv3 user: " V3USER
  if [ "$V3LEVEL" != "noAuthNoPriv" ] && [ -z "$V3AUTHPASS" ]; then read -r -s -p "v3 auth password (hidden): " V3AUTHPASS; echo; fi
  if [ "$V3LEVEL" = "authPriv" ] && [ -z "$V3PRIVPASS" ]; then read -r -s -p "v3 priv password (hidden): " V3PRIVPASS; echo; fi
fi

case "$VER" in
  2c) AUTH=(-v2c -c "$COMM");;
  3)  AUTH=(-v3 -l "$V3LEVEL" -u "$V3USER")
      [ "$V3LEVEL" != "noAuthNoPriv" ] && AUTH+=(-a "$V3AUTHP" -A "$V3AUTHPASS")
      [ "$V3LEVEL" = "authPriv" ] && AUTH+=(-x "$V3PRIVP" -X "$V3PRIVPASS");;
  *)  echo "Version must be 2c or 3 (v1 cannot read Counter64 capacity values)."; exit 2;;
esac
COMMON=(-t "$TIMEOUT" -r "$RETRIES" -On)

STAMP=$(date +%Y%m%d-%H%M%S)
OUTDIR="$(cd "$(dirname "$0")" && pwd)/results/$STAMP"
mkdir -p "$OUTDIR"
REPORT="$OUTDIR/report.txt"
log() { printf '%s\n' "$*" | tee -a "$REPORT"; }
strip() { sed $'s/\e\\[[0-9;]*m//g'; }

PASS=0; WARN=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  %s[PASS]%s %s\n' "$G" "$N" "$*"; printf '  [PASS] %s\n' "$*" >>"$REPORT"; }
warn() { WARN=$((WARN+1)); printf '  %s[WARN]%s %s\n' "$Y" "$N" "$*"; printf '  [WARN] %s\n' "$*" >>"$REPORT"; }
bad()  { FAIL=$((FAIL+1)); printf '  %s[FAIL]%s %s\n' "$R" "$N" "$*"; printf '  [FAIL] %s\n' "$*" >>"$REPORT"; }
info() { printf '         %s\n' "$*" | tee -a "$REPORT"; }

# ---------- one SNMP GET -> sets T (type) V (value) S (state: OK|NOSUCH|TIMEOUT|ERR) ----------
snmp_get() {  # $1 host  $2 oid  [$3.. extra auth override]
  local host="$1" oid="$2" out rest; shift 2
  local auth=("${AUTH[@]}"); [ $# -gt 0 ] && auth=("$@")
  out=$(snmpget "${auth[@]}" "${COMMON[@]}" "$host" "$oid" 2>&1 | head -n 1)
  T=""; V=""
  case "$out" in
    *Timeout*|*"No Response"*) S="TIMEOUT"; V="$out"; return;;
    *"No Such"*|*"No more variables"*) S="NOSUCH"; return;;
    *" = "*) rest="${out#* = }"
             if [[ "$rest" == *": "* ]]; then T="${rest%%: *}"; V="${rest#*: }"; else T="?"; V="$rest"; fi
             V="${V#\"}"; V="${V%\"}"; S="OK";;
    *) S="ERR"; V="$out";;
  esac
}

human_bytes() { awk -v b="$1" 'BEGIN{ if (b !~ /^[0-9]+$/) {print "n/a"; exit}
  printf "%.2f TiB (%.2f TB)", b/1099511627776, b/1000000000000 }'; }
health_txt() { case "$1" in 0) echo "ok (0)";; 1) echo "attn (1) - needs attention";; 2) echo "down (2)";; 3) echo "invalid (3)";; *) echo "unknown ($1)";; esac; }

# ---------- OIDs (ISILON-MIB, enterprise 12124) ----------
SYS_DESCR=.1.3.6.1.2.1.1.1.0; SYS_OID=.1.3.6.1.2.1.1.2.0; SYS_UP=.1.3.6.1.2.1.1.3.0; SYS_NAME=.1.3.6.1.2.1.1.5.0
C_NAME=.1.3.6.1.4.1.12124.1.1.1.0;  C_HEALTH=.1.3.6.1.4.1.12124.1.1.2.0
C_NODES=.1.3.6.1.4.1.12124.1.1.4.0; C_CONF=.1.3.6.1.4.1.12124.1.1.5.0
C_ONLINE=.1.3.6.1.4.1.12124.1.1.6.0; C_OFFLINE=.1.3.6.1.4.1.12124.1.1.7.0
IFS_TOTAL=.1.3.6.1.4.1.12124.1.3.1.0; IFS_USED=.1.3.6.1.4.1.12124.1.3.2.0
IFS_AVAIL=.1.3.6.1.4.1.12124.1.3.3.0; IFS_FREE=.1.3.6.1.4.1.12124.1.3.4.0
N_NAME=.1.3.6.1.4.1.12124.2.1.1.0;  N_HEALTH=.1.3.6.1.4.1.12124.2.1.2.0
N_TYPE=.1.3.6.1.4.1.12124.2.1.3.0;  N_RO=.1.3.6.1.4.1.12124.2.1.4.0
DISK_TABLE=.1.3.6.1.4.1.12124.2.52.1

log "Isilon SNMP test v$VERSION   $(date '+%Y-%m-%d %H:%M:%S')   from $(hostname)"
log "SNMP version: v$VER  (credentials are never written to this report)"
log "Results folder: $OUTDIR"

IFS=',' read -r -a HOSTS <<<"$HOSTS_CSV"
for H in "${HOSTS[@]}"; do
  H="${H// /}"; [ -z "$H" ] && continue
  log ""; log "${B}==================== $H ====================${N}"

  # 1. reachability / basic MIB-II
  log "${B}[1] Basic SNMP response (MIB-II system)${N}"
  snmp_get "$H" "$SYS_DESCR"
  if [ "$S" != "OK" ]; then
    bad "No SNMP answer from $H ($S): $V"
    info "Check: SNMP service enabled on OneFS (isi snmp settings view) · v$VER enabled ·"
    info "       community / v3 user correct · UDP 161 open VM -> node · VM network can reach this IP"
    continue
  fi
  ok "sysDescr  = $V"
  snmp_get "$H" "$SYS_OID";  [ "$S" = OK ] && ok "sysObjectID = $V   <- LSC uses this to match a device template (.plg1)"
  snmp_get "$H" "$SYS_NAME"; [ "$S" = OK ] && ok "sysName   = $V"
  snmp_get "$H" "$SYS_UP";   [ "$S" = OK ] && ok "sysUpTime = $V"

  # 2. cluster status
  log "${B}[2] Cluster status (same answer from every node)${N}"
  snmp_get "$H" "$C_NAME";   [ "$S" = OK ] && ok "clusterName      $C_NAME = $V" || warn "clusterName $C_NAME -> $S"
  snmp_get "$H" "$C_HEALTH"
  if [ "$S" = OK ]; then
    if [ "$V" = "0" ]; then ok "clusterHealth    $C_HEALTH = $(health_txt "$V")  [type $T]"
    else warn "clusterHealth    $C_HEALTH = $(health_txt "$V")  [type $T]"; fi
    info "LSC idea: status module with mapping 0:OK,1:ATTN,2:DOWN,3:INVALID (alert when != 0)"
  else bad "clusterHealth $C_HEALTH -> $S (ISILON-MIB not answering?)"; fi
  snmp_get "$H" "$C_NODES"
  if [ "$S" = OK ]; then
    [ "$V" = "4" ] && ok "nodeCount        $C_NODES = $V  [type $T]" || warn "nodeCount        $C_NODES = $V (expected 4)  [type $T]"
  else bad "nodeCount $C_NODES -> $S"; fi
  snmp_get "$H" "$C_CONF";    [ "$S" = OK ] && ok "configuredNodes  $C_CONF = '$V'"
  snmp_get "$H" "$C_ONLINE";  [ "$S" = OK ] && ok "onlineNodes      $C_ONLINE = '$V'"
  snmp_get "$H" "$C_OFFLINE"
  if [ "$S" = OK ]; then
    if [ -z "$V" ] || [ "$V" = "0" ]; then ok "offlineNodes     $C_OFFLINE = '$V' (none offline)"
    else warn "offlineNodes     $C_OFFLINE = '$V'"; fi
  fi

  # 3. capacity (64-bit)
  log "${B}[3] Capacity (/ifs) — expected type Counter64${N}"
  declare -A CAP=()
  for pair in "Total:$IFS_TOTAL" "Used:$IFS_USED" "Available:$IFS_AVAIL" "Free:$IFS_FREE"; do
    name="${pair%%:*}"; oid="${pair#*:}"
    snmp_get "$H" "$oid"
    if [ "$S" = OK ]; then
      CAP[$name]="$V"
      if [[ "$T" == Counter64* ]]; then ok "$(printf '%-10s' "$name") $oid = $V  = $(human_bytes "$V")  [type $T]"
      else warn "$(printf '%-10s' "$name") $oid = $V  [type $T — not Counter64, check LSC parsing]"; fi
    else bad "$name $oid -> $S"; fi
  done
  if [ -n "${CAP[Total]:-}" ] && [ -n "${CAP[Used]:-}" ]; then
    pct=$(awk -v u="${CAP[Used]}" -v t="${CAP[Total]}" 'BEGIN{ if (t>0) printf "%.1f", u*100/t; else print "n/a"}')
    info "Used % = Used / Total = $pct %   (LSC: needs a two-OID calc module, or monitor Used/Available bytes directly)"
    if [ -n "${CAP[Available]:-}" ]; then
      diff=$(awk -v u="${CAP[Used]}" -v a="${CAP[Available]}" -v t="${CAP[Total]}" 'BEGIN{ printf "%.1f", (t-u-a)*100/t }')
      info "Total - Used - Available = $diff % of Total (OneFS reserves / VHS; a few % is normal)"
    fi
  fi
  if [ "$VER" = "2c" ] && [ -n "${CAP[Total]:-}" ]; then
    snmp_get "$H" "$IFS_TOTAL" -v1 -c "$COMM"
    if [ "$S" = OK ]; then warn "SNMPv1 also returned Total ($V) — unusual; still use v2c in LSC for 64-bit values"
    else ok "SNMPv1 cannot read Total ($S) — as expected for Counter64. => In LSC, register this device as SNMP v2c (or v3), NOT v1."; fi
  fi
  unset CAP

  # 4. node status (answer is for THIS node only)
  log "${B}[4] Node status — only for the node you queried ($H)${N}"
  snmp_get "$H" "$N_NAME"; [ "$S" = OK ] && ok "nodeName    $N_NAME = $V" || warn "nodeName $N_NAME -> $S"
  snmp_get "$H" "$N_HEALTH"
  if [ "$S" = OK ]; then
    [ "$V" = "0" ] && ok "nodeHealth  $N_HEALTH = $(health_txt "$V")  [type $T]" || warn "nodeHealth  $N_HEALTH = $(health_txt "$V")  [type $T]"
  else warn "nodeHealth $N_HEALTH -> $S"; fi
  snmp_get "$H" "$N_TYPE"; [ "$S" = OK ] && ok "nodeType    $N_TYPE = $V"
  snmp_get "$H" "$N_RO";   [ "$S" = OK ] && ok "readOnly    $N_RO = $V"
  info "To monitor every node's state in LSC, register each node IP (or use cluster health + offlineNodes)."

  # 5. disks
  log "${B}[5] Disk table (walk $DISK_TABLE)${N}"
  DISKF="$OUTDIR/${H}_disk-table.txt"
  WALK=snmpwalk; [ "$VER" != "1" ] && command -v snmpbulkwalk >/dev/null && WALK=snmpbulkwalk
  $WALK "${AUTH[@]}" "${COMMON[@]}" "$H" "$DISK_TABLE" >"$DISKF" 2>&1
  rows=$(grep -c ' = ' "$DISKF" || true)
  if [ "$rows" -gt 0 ] && ! grep -q "No Such" "$DISKF"; then
    ok "disk table answered: $rows values saved to $(basename "$DISKF")"
    # column .5 is diskStatus in ISILON-MIB (verify against the walk file)
    st=$(grep "^$DISK_TABLE\.1\.5\." "$DISKF" | sed 's/.*: //; s/"//g' | sort | uniq -c | sed 's/^ *//')
    if [ -n "$st" ]; then
      info "diskStatus summary (column .5 — confirm in the walk file):"
      while IFS= read -r l; do info "   $l"; done <<<"$st"
      grep "^$DISK_TABLE\.1\.5\." "$DISKF" | grep -viE 'HEALTHY|L3' >/dev/null && warn "some disks are not HEALTHY — check $(basename "$DISKF")"
    fi
  else
    warn "disk table did not answer at $DISK_TABLE — see $(basename "$DISKF")"
  fi

  # 6. full walk for reference
  if [ "$FULLWALK" = 1 ]; then
    log "${B}[6] Full ISILON-MIB walk (reference for choosing LSC modules)${N}"
    FW="$OUTDIR/${H}_isilon-mib-walk.txt"
    timeout 300 $WALK "${AUTH[@]}" "${COMMON[@]}" "$H" .1.3.6.1.4.1.12124 >"$FW" 2>&1
    ok "$(grep -c ' = ' "$FW" || true) values saved to $(basename "$FW")"
  fi
done

log ""
log "${B}SUMMARY:${N} PASS=$PASS  WARN=$WARN  FAIL=$FAIL"
log "Report: $REPORT"
log "NOTE: results contain customer device details (names, serials, IPs). Do not upload them publicly."
# keep the saved report free of colour codes
strip <"$REPORT" >"$REPORT.tmp" && mv "$REPORT.tmp" "$REPORT"
[ "$FAIL" -eq 0 ]
