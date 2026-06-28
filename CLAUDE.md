# proxmox-winvm

One-command, fully-unattended **legacy Windows VMs on Proxmox**, for RE /
cross-binary work. A Docker-free reuse of dockur/windows' unattended machinery.

## Architecture

`./provision.sh <version> <vmid>` does:
1. Download the version's ISO (mirror fallback + sha256; `.7z` auto-extracted)
   into the Proxmox ISO storage.
2. Render the answer template into a 1.44 MB FAT floppy: `WINNT.SIF` (pre-Vista)
   or `autounattend.xml` (Vista+), which Windows Setup auto-reads from `A:`.
3. `qm create` with driver-free hardware (i440fx, IDE disk, e1000 NIC), the ISO
   as CD-ROM, the floppy attached, boot order CD -> disk.
4. The unattended install runs.

Files:
- `provision.sh` — provisioner (arg parsing, orchestration).
- `lib/winvm-lib.sh` — download / checksum / render / floppy helpers.
- `versions/*.conf` — per-version: ISO, key, answer file, Proxmox hardware.
  Sourced as bash; CLI flags override.
- `answer/*.tmpl` — `WINNT.SIF` / `autounattend.xml` templates with `@VARS@`.

## CRITICAL: the authoring sandbox is not a Proxmox host

The dev sandbox where this was written has **no `qm`, `pvesm`, `qemu`, or
ISO/floppy build tools, and is not root**. You cannot create or boot a real VM
here. Therefore:
- Validate with `./provision.sh <ver> <vmid> --dry-run` (prints the exact `qm`
  commands; works off-Proxmox without root).
- `bash -n provision.sh lib/winvm-lib.sh` for syntax.
- Unit-test rendering:
  `( source lib/winvm-lib.sh; source versions/xp.conf; render_answer answer/xp.sif.tmpl /tmp/out )`.
- The **real install only happens on the Proxmox host** (root + the apt deps).
  Anything touching `qm` or an actual install must be reported as "needs a
  real-host test", never claimed verified from here.

## Provenance — reuse, don't reinvent

The answer files, the no-activation Microsoft generic keys, and the ISO mirror
URLs all come from **dockur/windows** (github.com/dockur/windows —
`src/define.sh` and `assets/`). When adding or fixing a version, pull from there
rather than guessing; dockur is the upstream source of truth for the unattended
content. (We deliberately do NOT use Docker — only the assets + the qemu launch.)

## Adding a version (the whole point)

Two files, no code change:
1. `versions/<name>.conf` — copy `xp.conf`; set `ISO_URLS`, `ISO_SHA256`,
   `ISO_IS_7Z`, `ANSWER_TEMPLATE`, `ANSWER_FILENAME`, `PRODUCT_KEY`, `OSTYPE`
   (Proxmox: `wxp` `w2k` `win7` `win8` `win10` `win11` `w2k3` …), and hardware.
2. `answer/<name>.{sif,xml}.tmpl` — pre-Vista = `WINNT.SIF`
   (`ANSWER_FILENAME=WINNT.SIF`); Vista+ = `autounattend.xml`. Placeholders:
   `@KEY@ @USERNAME@ @PASSWORD@ @ORG@ @COMPUTERNAME@ @WIDTH@ @HEIGHT@ @TIMEZONE@
   @AUTOLOGONCOUNT@` (extend `render_answer` if you add more).

## Gotchas / design facts

- **Floppy via raw qemu args.** Proxmox has no native floppy, so the answer
  floppy is attached with `qm set <vmid> --args "-fda <path>"`. Answer files
  must be CRLF — `build_floppy` normalises that.
- **IDE + e1000 = zero install-time drivers.** Keep it that way for "just
  works". VirtIO is a later perf optimisation (needs `$OEM$` driver injection,
  i.e. the dockur ISO-rebuild path, not the floppy path).
- **`MACHINE=""`** → Proxmox default i440fx, which is correct for XP/2000/7.
  Do NOT use q35 for these. Pin a `pc-i440fx-X.Y` only if a host demands it.
- **XP reboots + "press any key to boot from CD"**: with boot order CD->disk the
  prompt times out and falls through to disk, so the install stays hands-off
  (just slower). The floppy only strictly matters at text-mode; Setup copies the
  answer file to disk for the GUI phase.
- **ISOs/floppies are not in-repo** (`.gitignore`: `*.iso *.flp *.part`); they
  live under `/var/lib/vz/`.
- **Status honesty.** XP + win2k are solid (the `WINNT.SIF`-floppy method is
  well-trodden, dry-run-verified). win7 is the `autounattend.xml` extension
  example using dockur's proven file, but its full install was **not tested**.
  Don't upgrade those claims without a real-host run.

## Conventions

- Bash with `set -euo pipefail`; helpers in `lib/`; version `.conf` files are
  sourced bash.
- Commits: a leading emoji (`✨` feature, `🩹` fix, `📝` docs) + one-line summary
  + a wrapped body — matching the user's other repos.
