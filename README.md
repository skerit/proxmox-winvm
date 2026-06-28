# proxmox-winvm

Create **fully-unattended legacy Windows VMs on Proxmox** with one command.
Built for reverse-engineering / cross-binary work (e.g. running an original
Windows binary, or two networked instances for DirectPlay testing) but useful
for any "I need a throwaway Windows box" situation.

It reuses dockur/windows' approach (the proven `WINNT.SIF` / `autounattend.xml`
answer files, the no-activation MS generic keys, the same ISO mirrors) **without
Docker** — just `qm`, a download, and a tiny answer-file floppy.

```
./provision.sh xp 9001 --start
```

That downloads the XP SP3 ISO, builds an unattended-install floppy, creates VM
9001 (i440fx + IDE + e1000, so no extra drivers), boots it, and walks through XP
setup hands-free to an auto-logged-in desktop with RDP enabled.

## How it works

1. **ISO** — downloaded from the configured mirrors (with checksum verify; `.7z`
   media is auto-extracted), placed in your Proxmox ISO storage.
2. **Answer floppy** — the version's answer template (`answer/*.tmpl`) is rendered
   (product key, user, resolution substituted) and written to a 1.44 MB FAT
   floppy as `WINNT.SIF` (XP/2000) or `autounattend.xml` (Vista+). Windows Setup
   auto-reads the answer file from drive `A:`.
3. **VM** — `qm create` with hardware that needs no install-time drivers
   (i440fx, IDE disk, e1000 NIC), the ISO as a CD-ROM, the floppy attached via
   raw qemu `-args`, boot order CD→disk.
4. The install runs unattended. XP reboots a couple of times — let the "press any
   key to boot from CD" prompts time out (they fall through to the disk).

## Prerequisites (on the Proxmox host, as root)

```
apt-get install -y dosfstools mtools p7zip-full curl
```
(`qm` and `pvesm` ship with Proxmox.) Then copy this directory to the host and
run `./provision.sh`.

Preview without a Proxmox host or root using `--dry-run` — it prints the exact
`qm` commands it would run.

## Usage

```
./provision.sh <version> <vmid> [options]

  --name NAME           VM name            (default winvm-<version>-<vmid>)
  --bridge BR           network bridge     (default vmbr0)
  --storage STORE       disk storage       (default local-lvm)
  --iso-storage STORE   ISO storage        (default local)
  --disk GB / --memory MB / --cores N      hardware overrides
  --start               start the VM after creating it
  --dry-run             print the commands instead of running them
```

Examples:
```
./provision.sh xp    9001 --start
./provision.sh win2k 9002 --bridge vmbr1
./provision.sh win7  9003 --disk 60 --memory 4096
```

Default login for the VMs: **re / re** (change in the version `.conf`).

## After the install

```
qm set <vmid> --delete args          # detach the install floppy
qm set <vmid> --boot order=ide0      # boot from disk
qm set <vmid> --ide2 none            # (optional) detach the CD
```

Make it a reusable base:
```
qm template <vmid>
qm clone <vmid> <newid> --name re-xp-a
```

## The DirectPlay (two-instance) use-case

This is exactly the cross-binary setup the Wine route couldn't do:

1. Build one XP VM, install your target, `qm template` it.
2. `qm clone` it twice onto a **private bridge** (a `vmbrX` with no uplink).
3. They're now on a real isolated LAN — DirectPlay enumeration just works.
4. Capture inter-VM traffic at the host bridge: `tcpdump -i vmbrX -w cap.pcap`
   (no in-guest tooling), then diff the bytes you care about.

## Adding a new Windows version

Two files, no code changes:

1. `versions/<name>.conf` — copy `xp.conf`, set `ISO_URLS` + `ISO_SHA256`, the
   `ANSWER_TEMPLATE`/`ANSWER_FILENAME`, `PRODUCT_KEY`, and `OSTYPE` (Proxmox
   ostype: `wxp`, `w2k`, `win7`, `win8`, `win10`, `win11`, `w2k3`, …).
2. `answer/<name>.{sif,xml}.tmpl` — the answer file. Pre-Vista uses `WINNT.SIF`
   (`ANSWER_FILENAME=WINNT.SIF`); Vista+ uses `autounattend.xml`. dockur's
   `assets/*.xml` are good starting points; substitutable placeholders are
   `@KEY@ @USERNAME@ @PASSWORD@ @ORG@ @COMPUTERNAME@ @WIDTH@ @HEIGHT@
   @TIMEZONE@ @AUTOLOGONCOUNT@`.

Then `./provision.sh <name> <vmid>`.

## Status / caveats

- **XP and Windows 2000** — the `WINNT.SIF`-floppy mechanism is well-trodden and
  the generated commands were verified via `--dry-run`. These are the solid ones.
- **Windows 7** — provided as the autounattend.xml extension example using
  dockur's proven answer file, but the full Win7 install was **not** tested here;
  watch the first run.
- Everything was authored off-Proxmox (no `qm`/`qemu` in the build sandbox), so
  **watch the first real install on the web console** and adjust the `.conf` if
  your Proxmox/QEMU version is fussy (e.g. pin `MACHINE`).
- The product keys are Microsoft's own generic/VLK keys (XP/2000 skip
  activation). These OSes are abandoned/unsupported; use is the usual personal-RE
  call. ISO mirrors are the same public ones dockur uses.

## Files

```
provision.sh            one-command provisioner
lib/winvm-lib.sh        download/checksum/render/floppy helpers
versions/*.conf         per-version: ISO, key, answer file, Proxmox hardware
answer/*.tmpl           WINNT.SIF / autounattend.xml templates
```
