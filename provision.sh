#!/usr/bin/env bash
#
# provision.sh -- create a fully-unattended legacy Windows VM on Proxmox.
#
#   ./provision.sh <version> <vmid> [options]
#
# Example:
#   ./provision.sh xp 9001 --start
#
# Run as root on the Proxmox host. See README.md.
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/winvm-lib.sh
source "$HERE/lib/winvm-lib.sh"

usage() {
  cat <<EOF
Usage: $0 <version> <vmid> [options]

  <version>   one of versions/*.conf without the extension (e.g. xp, win2k, win7)
  <vmid>      Proxmox VM id (e.g. 9001)

Options (override the version .conf):
  --name NAME           VM name           (default winvm-<version>-<vmid>)
  --bridge BR           network bridge    (default vmbr0)
  --storage STORE       disk storage      (default local-lvm)
  --iso-storage STORE   ISO storage       (default local)
  --disk GB             disk size in GB
  --memory MB           RAM in MB
  --cores N             vCPU cores
  --start               start the VM immediately after creating it
  --dry-run             print the qm/build commands instead of running them
  -h, --help            this help

Available versions:
$(for f in "$HERE"/versions/*.conf; do [ -e "$f" ] && echo "  - $(basename "${f%.conf}")"; done)
EOF
}

[ $# -lt 2 ] && { usage; exit 1; }
case "$1" in -h|--help) usage; exit 0;; esac

VERSION="$1"; VMID="$2"; shift 2
CONF="$HERE/versions/${VERSION}.conf"
[ -f "$CONF" ] || die "unknown version '$VERSION' (no $CONF)"
[[ "$VMID" =~ ^[0-9]+$ ]] || die "vmid must be numeric, got '$VMID'"

# Defaults that a .conf or a flag may override.
BRIDGE="vmbr0"; STORAGE="local-lvm"; ISO_STORAGE="local"
NAME=""; START=0; DRY_RUN=0

# shellcheck source=/dev/null
source "$CONF"

# CLI overrides (after sourcing the conf so flags win).
while [ $# -gt 0 ]; do
  case "$1" in
    --name)        NAME="$2"; shift 2;;
    --bridge)      BRIDGE="$2"; shift 2;;
    --storage)     STORAGE="$2"; shift 2;;
    --iso-storage) ISO_STORAGE="$2"; shift 2;;
    --disk)        DISK_GB="$2"; shift 2;;
    --memory)      MEMORY_MB="$2"; shift 2;;
    --cores)       CORES="$2"; shift 2;;
    --start)       START=1; shift;;
    --dry-run)     DRY_RUN=1; shift;;
    -h|--help)     usage; exit 0;;
    *) die "unknown option: $1";;
  esac
done
export DRY_RUN
[ -z "$NAME" ] && NAME="winvm-${VERSION}-${VMID}"

if [ "$DRY_RUN" != 1 ]; then
  require_cmds qm pvesm curl sha256sum
  [ "$(id -u)" = 0 ] || die "run as root on the Proxmox host (or use --dry-run)"
fi

# --- 1. ISO ---------------------------------------------------------------
ISO_DIR="$(dirname "$(pvesm path "${ISO_STORAGE}:iso/${ISO_NAME}" 2>/dev/null || echo "/var/lib/vz/template/iso/${ISO_NAME}")")"
ISO_PATH="${ISO_DIR}/${ISO_NAME}"
WORK="/var/lib/vz/winvm"
FLOPPY="${WORK}/${VMID}-${VERSION}.flp"
if [ "$DRY_RUN" = 1 ]; then
  msg "[dry-run] ISO  -> ${ISO_PATH}  (mirrors: ${ISO_URLS})"
  msg "[dry-run] floppy -> ${FLOPPY}  (answer ${ANSWER_FILENAME} from ${ANSWER_TEMPLATE})"
else
  mkdir -p "$ISO_DIR" "$WORK"
  msg "ISO target: ${ISO_PATH}"
  # shellcheck disable=SC2086
  download_iso "${ISO_PATH}" "${ISO_IS_7Z:-no}" "${ISO_SHA256:-}" ${ISO_URLS}
  # --- 2. unattended answer floppy ---
  ANSWER_OUT="$(mktemp)"
  render_answer "$HERE/answer/${ANSWER_TEMPLATE}" "$ANSWER_OUT"
  build_floppy "$FLOPPY" "$ANSWER_OUT" "${ANSWER_FILENAME}"
  rm -f "$ANSWER_OUT"
fi

# --- 3. create the Proxmox VM --------------------------------------------
msg "creating VM ${VMID} (${NAME}) -- ${LABEL}"
QM_ARGS=(
  --name "$NAME"
  --ostype "${OSTYPE}"
  --bios seabios
  --memory "${MEMORY_MB}"
  --cores "${CORES}" --sockets "${SOCKETS:-1}"
  --cpu "${CPU_TYPE:-host}"
  --vga "${VGA:-std}"
  --tablet 1
  --net0 "${NIC_MODEL},bridge=${BRIDGE}"
  --"${DISK_BUS}"0 "${STORAGE}:${DISK_GB}"
  --ide2 "${ISO_STORAGE}:iso/${ISO_NAME},media=cdrom"
  --boot "order=ide2;${DISK_BUS}0"
)
# Pin a machine type only if the .conf set one; otherwise Proxmox's default
# (pc-i440fx-<current>) is used, which is exactly what XP/2000 want.
[ -n "${MACHINE:-}" ] && QM_ARGS+=(--machine "${MACHINE}")
run_or_echo qm create "$VMID" "${QM_ARGS[@]}"

# Attach the answer floppy via raw qemu args (Proxmox has no native floppy).
run_or_echo qm set "$VMID" --args "-fda ${FLOPPY}"

# Stash how this VM was made (handy for cloning / rebuilds).
run_or_echo qm set "$VMID" --description "Unattended ${LABEL}
Created by proxmox-winvm (provision.sh ${VERSION}).
Answer floppy: ${FLOPPY}
Login: ${USERNAME:-re} / ${PASSWORD:-re}
After install: detach the floppy (qm set ${VMID} --delete args) and set boot to disk."

msg "VM ${VMID} created."
if [ "$START" = 1 ]; then
  msg "starting VM ${VMID} -- watch the unattended install on the console:  qm terminal ${VMID}  or the web console"
  run_or_echo qm start "$VMID"
else
  msg "start it with:  qm start ${VMID}   (then watch the web console)"
fi

cat <<EOF

Next:
  * Watch the install on the Proxmox web console (it is hands-off; XP reboots a
    couple of times -- let the 'press any key to boot from CD' prompts time out).
  * When you reach the desktop, log in is automatic (${USERNAME:-re}/${PASSWORD:-re}).
  * Then tidy up:
      qm set ${VMID} --delete args            # detach the install floppy
      qm set ${VMID} --boot order=${DISK_BUS}0 # boot from disk
      qm set ${VMID} --ide2 none              # (optional) detach the CD
  * To make it a reusable base:  qm template ${VMID}   then  qm clone ...
EOF
