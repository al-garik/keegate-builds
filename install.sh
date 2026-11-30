#!/bin/sh
# keegate installer — one-command install on Keenetic/Netcraze + Entware.
# Public channel: GitHub Releases of OWNER/REPO (default al-garik/keegate-builds).
#
#   sh install.sh                # latest release, fresh install
#   sh install.sh --version v26.11.9
#   sh install.sh --dry-run      # detect arch, download, verify sha — touch nothing
#   sh install.sh --url BASE     # mirror layout: BASE/<tag>/<asset> + BASE/latest
#
# Requires: Entware installed (curl, sha256sum, /opt), root. Busybox-safe POSIX sh.
# The installer NEVER overwrites live config and never restarts a running xray
# without your explicit init command. Existing configs are IMPORTED (keegate
# import) into desired.json when no desired exists yet.
set -eu

OWNER="${OWNER:-al-garik}"
REPO="${REPO:-keegate-builds}"
TAG=""
DRY=0
BASE=""
D=/tmp/keegate-install

log() { echo "[keegate-install] $*"; }
die() { echo "[keegate-install] FATAL: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version) TAG="$2"; shift 2 ;;
    --url)     BASE="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    *) die "unknown flag: $1 (see header)" ;;
  esac
done

[ "$(id -u)" = 0 ] || die "run as root (ssh root@192.168.1.1)"
command -v curl >/dev/null 2>&1 || die "curl not found — opkg install curl first"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum not found — is Entware mounted?"

# --- arch detect → asset suffix ----------------------------------------------
# Keenetic/Netcraze Entware universe: aarch64 (Peak/Titan/Ultra2/Giga2),
# mips little-endian softfloat (Hero/Ultra/Viva/Giant — uname says 'mips'),
# armv7 (rare LTE models, UNTESTED marker).
M=$(uname -m)
case "$M" in
  aarch64|arm64) A=arm64 ;;
  mips|mipsel)   A=mipsle ;;   # Keenetic mips is always mipsel; no BE models exist
  armv7l)        A=arm7; log "NOTE: armv7 assets are EXPERIMENTAL (untested upstream)" ;;
  *) die "unsupported arch '$M' (channel has: arm64, mipsle, arm7)" ;;
esac
log "arch: $M -> $A"

# --- resolve tag + asset URLs --------------------------------------------------
if [ -n "$BASE" ]; then
  [ -n "$TAG" ] || TAG=$(curl -fsSL --http1.1 --max-time 20 "$BASE/latest" | tr -d '[:space:]')
  asset_url() { echo "$BASE/$TAG/$1"; }
  files_url() { echo "$BASE/$TAG/SHA256SUMS"; }
else
  if [ -z "$TAG" ]; then
    # /releases/latest 302s to /releases/tag/vX.Y.Z — no API rate budget needed
    loc=$(curl -fsSLI --http1.1 -o /dev/null -w '%{url_effective}' \
          "https://github.com/$OWNER/$REPO/releases/latest" 2>/dev/null) || \
          die "cannot resolve latest release — check router internet access or pass --version"
    TAG=$(echo "$loc" | sed 's|.*/tag/||')
  fi
  case "$TAG" in v*) : ;; *) TAG="v$TAG" ;; esac
  RAW="https://github.com/$OWNER/$REPO/releases/download"
  asset_url() { echo "$RAW/$TAG/$1"; }
fi
log "tag: $TAG"

rm -rf "$D" && mkdir -p "$D/bin"
ASSETS="xray-linux-$A keegate-linux-$A keegated-linux-$A meta.json SHA256SUMS"
for a in $ASSETS; do
  log "downloading $a"
  curl -fSL --http1.1 --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 300 \
       -o "$D/$a" "$(asset_url "$a")" || die "download failed: $a (retry later or use --url mirror)"
done

# --- integrity: verify THIS ARCH assets against SHA256SUMS, cross-check meta.json ---
# SHA256SUMS lists every arch in the release; we downloaded only ours. Targeted check
# + meta.json cross-check (two independent manifests must agree on each binary's hash).
( cd "$D" && grep "linux-$A\$" SHA256SUMS > sums-$A && sha256sum -c sums-$A >/dev/null ) \
  || die "SHA256SUMS mismatch — corrupt or MITM'd download, refusing"
for f in xray-linux-$A keegate-linux-$A keegated-linux-$A; do
  sh=$(awk -v n="$f" '$2==n{print $1}' "$D/SHA256SUMS")
  grep -q "\"$f\": *\"$sh\"" "$D/meta.json" || die "meta.json disagrees with SHA256SUMS on $f — refusing"
done
log "integrity verified (3 binaries, SHA256SUMS x meta.json cross-check)"

if [ "$DRY" = 1 ]; then
  log "dry-run: all good — arch $A, tag $TAG, downloads verified; nothing installed"
  exit 0
fi

# --- live guard ------------------------------------------------------------------
if pidof keegated >/dev/null 2>&1 || { [ -f /opt/bin/keegate ] && /opt/bin/keegate 2>/dev/null | grep -q '^usage: keegate'; }; then
  log "existing keegate detected — this is the UPDATE path: binaries swap .new+mv, config untouched"
fi

# --- install binaries (atomic) -----------------------------------------------------
mkdir -p /opt/bin /opt/sbin /opt/etc/keegate /opt/var/keegate /opt/var/log/keegate /opt/etc/keegate/lists /opt/etc/init.d
for pair in "xray-linux-$A /opt/sbin/xray" "keegate-linux-$A /opt/bin/keegate" "keegated-linux-$A /opt/bin/keegated"; do
  set -- $pair
  head -c4 "$D/$1" | grep -q ELF || die "$1 is not an ELF binary"
  cp "$D/$1" "$2.new" && chmod 0755 "$2.new" && mv -f "$2.new" "$2"
  log "installed $2"
done

# --- init + config templates (never clobber) ----------------------------------------
RA="https://raw.githubusercontent.com/$OWNER/$REPO/main/files"
curl -fsSL --http1.1 -o /opt/etc/init.d/S05keegate "$RA/S05keegate" && chmod 755 /opt/etc/init.d/S05keegate \
  || die "fetch S05keegate failed"
[ -f /opt/etc/keegate/keegated.conf ] || { curl -fsSL --http1.1 -o /opt/etc/keegate/keegated.conf "$RA/keegated.conf.sample" || die "fetch conf sample failed"; log "wrote keegated.conf (sample)"; }
[ -f /opt/etc/keegate/subscriptions.conf ] || : > /opt/etc/keegate/subscriptions.conf

# --- config import (xkeen-era or any confdir that parses) ----------------------------
if [ ! -f /opt/var/keegate/desired.json ]; then
  for cd in /opt/etc/xray/configs; do
    if [ -d "$cd" ] && ls "$cd"/0*.json >/dev/null 2>&1; then
      log "importing $cd -> desired.json (strict import: nothing silently dropped)"
      XRAY_LOCATION_ASSET=/opt/etc/xray/dat /opt/bin/keegate import "$cd" > "$D/desired.json" \
        && mv "$D/desired.json" /opt/var/keegate/desired.json && chmod 600 /opt/var/keegate/desired.json \
        || die "strict import failed — see message above; fix config or convert by hand"
      break
    fi
  done
fi

# --- guardian cron (idempotent) ------------------------------------------------------
( crontab -l 2>/dev/null | grep -v '^\s*#' ) > "$D/cron" || : > "$D/cron"
grep -q 'S05keegate status' "$D/cron" || \
  echo '*/5 * * * * /opt/etc/init.d/S05keegate status >/dev/null 2>&1 || /opt/etc/init.d/S05keegate start' >> "$D/cron"
grep -q 'keegate update check' "$D/cron" || \
  echo '17 5 * * * /opt/bin/keegate update check -github=${OWNER}/${REPO} >> /opt/var/log/keegate/update_check.log 2>&1' >> "$D/cron"
crontab "$D/cron"
log "cron: guardian+check ensured"

rm -rf "$D"
log "DONE. next steps:"
log "  1) review /opt/etc/keegate/keegated.conf (http bind, flags)"
log "  2) if you came from xkeen: run the cutover (see README) to stop xkeen + move firewall"
log "  3) /opt/etc/init.d/S05keegate start  →  UI at http://<router>:9090"
