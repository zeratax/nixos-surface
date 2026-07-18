# Post-Install Notes

## Change your password
```bash
passwd
```
The initial password is `changeme`.

## ~~Switch to the linux-surface kernel~~ (Done)

The `microsoft-surface-pro-intel` nixos-hardware module is now active in
`flake.nix`. The linux-surface kernel, IPTS patches, and Surface hardware
support are applied automatically.

## ~~Enable Secure Boot~~ (Done)

Secure Boot is handled by the Limine bootloader module (not Lanzaboote).
The Limine module from nixpkgs-unstable is imported in `flake.nix` for
`autoEnrollKeys` and `autoGenerateKeys` support.

Configuration in `modules/base.nix`:
```nix
boot.loader.limine.secureBoot.enable = true;
boot.loader.limine.secureBoot.autoGenerateKeys = true;
boot.loader.limine.secureBoot.autoEnrollKeys.enable = true;
boot.loader.limine.secureBoot.autoEnrollKeys.extraArgs = [ "--microsoft" ];
```

Key enrollment happens automatically during rebuild — no manual UEFI
Setup Mode or `sbctl enroll-keys` needed. The `--microsoft` flag keeps
Microsoft's keys for Surface firmware updates and option ROMs.

The module only signs the Limine EFI binary. Kernels are protected by
BLAKE2b hashes in `limine.conf`, which is enrolled with `limine enroll-config`.
**Do not sign kernels manually with `sbctl sign`** — this changes the files
and breaks the hash chain.

Select "Microsoft & 3rd Party CA" in the Surface UEFI for Secure Boot.

**Note:** The Surface Type Cover does not work during the LUKS password
prompt (SAM bus doesn't initialize in the initrd). TPM-based LUKS unlock
is needed to avoid requiring a USB keyboard.

## ~~TPM2 LUKS Unlock~~ (Done)

Disk encryption is automatically unlocked via TPM2 bound to PCR 7
(Secure Boot state). If Secure Boot is tampered with or disabled, the
TPM refuses to release the key and falls back to the password prompt.

Configuration in `modules/base.nix`:
```nix
boot.initrd.systemd.enable = true;
boot.initrd.systemd.tpm2.enable = true;
boot.initrd.luks.devices.cryptroot.crypttabExtraOpts = [ "tpm2-device=auto" "tpm2-pcrs=7" ];
```

Enrollment was done with:
```bash
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 /dev/nvme0n1p2
```

LUKS keyslot 0 = password (fallback), keyslot 1 = TPM2.

If TPM unlock breaks (firmware update, Secure Boot key change), boot
with a USB keyboard to enter the password, then re-enroll:
```bash
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/nvme0n1p2
```

## Apply dotfiles
```bash
nix run home-manager -- switch --flake github:zeratax/dotfiles#jonaa@surface
```

## Determinate Nix + FlakeHub Cache

Determinate Nix is enabled via `inputs.determinate.nixosModules.default` in
`flake.nix`. It replaces the Nix CLI/daemon with Determinate's distribution and
manages `/etc/nix/nix.conf`; our `nix.settings` from `modules/base.nix` are
written to `/etc/nix/nix.custom.conf` and included from there.

FlakeHub Cache ships with Determinate Nix. Authenticate the machine once so it
can pull (and, with a token, push) from the cache:
```bash
sudo determinate-nixd login
```
CI pushes to FlakeHub Cache automatically via GitHub OIDC — see
`.github/workflows/ci.yml` (Determinate CI, cache-only).

## Nixpkgs version
This install tracks nixos-26.05 (stable) with `nixpkgs-unstable` available via
the `unstable` overlay. The original repo was pinned to 24.11.

## Fixes applied during install
See `install-fixes.patch` for the full diff. Summary:
- Bumped nixpkgs 24.11 -> 25.05
- Removed `hardware.microsoft-surface` options (not exposed by nixos-hardware)
- Removed filesystem defs from hardware-configuration.nix (conflict with disko)
- Fixed `nerd-fonts` package names for 25.05
- Renamed `hardware.pulseaudio` -> `services.pulseaudio` (25.05 rename)
- Fixed `xdg-desktop-portal-kde` -> `kdePackages.xdg-desktop-portal-kde`
- Added user `jonaa`
