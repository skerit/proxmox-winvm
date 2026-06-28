#!/usr/bin/env bash
# Helper functions for provision.sh. Sourced, not executed.

msg()  { echo -e "\e[1;32m[winvm]\e[0m $*"; }
warn() { echo -e "\e[1;33m[winvm] WARN:\e[0m $*" >&2; }
die()  { echo -e "\e[1;31m[winvm] ERROR:\e[0m $*" >&2; exit 1; }

# require_cmds cmd1 cmd2 ...
require_cmds() {
  local missing=()
  local c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing+=("$c"); done
  if [ ${#missing[@]} -gt 0 ]; then
    die "missing commands: ${missing[*]}
  on the Proxmox host: apt-get install -y dosfstools mtools p7zip-full curl
  (qm / pvesm come with Proxmox)"
  fi
}

# verify_sha <file> <sha256|"">
verify_sha() {
  local f="$1" want="$2" got
  [ -z "$want" ] && return 0
  got=$(sha256sum "$f" | cut -d' ' -f1)
  if [ "$got" = "$want" ]; then
    msg "checksum OK ($f)"
  else
    warn "checksum MISMATCH for $f
      got:  $got
      want: $want
    Continuing, but double-check the mirror you got it from."
  fi
}

# download_iso <dest_iso> <is_7z yes|no> <sha256|""> <url> [url...]
download_iso() {
  local dest="$1" is7z="$2" sha="$3"; shift 3
  if [ -f "$dest" ]; then
    msg "ISO already present: $dest (skipping download)"
    verify_sha "$dest" "$sha"
    return 0
  fi
  local tmp="${dest}.part" ok="" url
  for url in "$@"; do
    msg "downloading: $url"
    if curl -fL --retry 3 --retry-delay 3 -C - -o "$tmp" "$url"; then ok=1; break; fi
    warn "mirror failed: $url"
  done
  [ -n "$ok" ] || die "all mirrors failed for $(basename "$dest")"
  if [ "$is7z" = "yes" ]; then
    require_cmds 7z
    msg "extracting .7z -> .iso"
    local d iso; d=$(mktemp -d)
    7z x -y -o"$d" "$tmp" >/dev/null || die "7z extraction failed"
    iso=$(find "$d" -iname '*.iso' | head -1)
    [ -n "$iso" ] || die "no .iso found inside the .7z archive"
    mv "$iso" "$dest"; rm -rf "$d"; rm -f "$tmp"
  else
    mv "$tmp" "$dest"
  fi
  verify_sha "$dest" "$sha"
}

# render_answer <template> <out>   (substitutes @VARS@ from the sourced .conf)
render_answer() {
  local tmpl="$1" out="$2"
  sed -e "s|@KEY@|${PRODUCT_KEY:-}|g" \
      -e "s|@USERNAME@|${USERNAME:-re}|g" \
      -e "s|@PASSWORD@|${PASSWORD:-re}|g" \
      -e "s|@ORG@|${ORG:-RE Lab}|g" \
      -e "s|@COMPUTERNAME@|${COMPUTERNAME:-WINVM}|g" \
      -e "s|@WIDTH@|${WIDTH:-1024}|g" \
      -e "s|@HEIGHT@|${HEIGHT:-768}|g" \
      -e "s|@TIMEZONE@|${TIMEZONE:-85}|g" \
      -e "s|@AUTOLOGONCOUNT@|${AUTOLOGONCOUNT:-999}|g" \
      "$tmpl" > "$out"
}

# build_floppy <out_img> <rendered_answer> <name_on_floppy>
# Builds a 1.44MB FAT12 floppy with the answer file (CRLF) at its root.
build_floppy() {
  local img="$1" src="$2" name="$3" crlf
  require_cmds mkfs.msdos mcopy
  rm -f "$img"
  mkfs.msdos -C "$img" 1440 >/dev/null || die "mkfs.msdos failed"
  crlf=$(mktemp)
  sed 's/\r$//; s/$/\r/' "$src" > "$crlf"   # normalise to CRLF for Windows
  mcopy -i "$img" "$crlf" "::/${name}" || die "mcopy failed"
  rm -f "$crlf"
  msg "built install floppy: $img  (${name})"
}

# run_or_echo: in --dry-run mode, print; otherwise execute.
run_or_echo() {
  if [ "${DRY_RUN:-}" = "1" ]; then
    echo "  + $*"
  else
    "$@"
  fi
}
