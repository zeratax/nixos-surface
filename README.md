# NixOS Surface Pro 8

Flake-based NixOS configuration with two desktop environment options.

Home-manager is managed separately via [dotfiles](https://github.com/zeratax/dotfiles).

## Configurations

| Config | Command | Description |
|--------|---------|-------------|
| `surface` | `nixos-rebuild switch --flake .#surface` | KDE Plasma 6 Wayland + SDDM |
| `surface-niri` | `nixos-rebuild switch --flake .#surface-niri` | Niri + Quickshell + greetd |

## Structure

```
.
├── flake.nix
├── disko.nix                 # Disk partitioning (btrfs)
├── hardware-configuration.nix
└── modules/
    ├── base.nix              # Shared: boot, hardware, nix, audio
    ├── plasma.nix            # KDE Plasma 6
    └── niri.nix              # Niri compositor + Quickshell
```

## Features

**Hardware**
- linux-surface kernel (nixos-hardware)
- IPTS touchscreen + surface-control
- Intel graphics, Bluetooth, PipeWire

**System**
- systemd-boot, Plymouth
- Automatic garbage collection (weekly)
- Disko btrfs subvolumes (@root, @home, @nix, @persist, @log, @swap)

**Niri Setup**
- Scrollable-tiling Wayland compositor
- Quickshell (Qt/QML shell toolkit)
- fuzzel, mako, swaylock, swayidle
- greetd/tuigreet login

## Installation

### 1. Boot NixOS Installer

### 2. Network
```bash
nmcli device wifi connect "SSID" password "PASS"
```

### 3. Partition
```bash
nix-shell -p git
git clone https://github.com/zeratax/nixos-surface /tmp/config
cd /tmp/config

# Edit disko.nix if disk isn't /dev/nvme0n1
sudo nix --experimental-features "nix-command flakes" run github:nix-community/disko -- --mode disko ./disko.nix
```

### 4. Generate Hardware Config
```bash
nixos-generate-config --root /mnt --show-hardware-config > hardware-configuration.nix
```

### 5. Install
```bash
cp -r /tmp/config/* /mnt/etc/nixos/
cd /mnt/etc/nixos

# Plasma
sudo nixos-install --flake .#surface

# Or Niri
sudo nixos-install --flake .#surface-niri
```

### 6. Reboot & Apply Dotfiles
```bash
# After reboot, apply home-manager from dotfiles
nix run home-manager -- switch --flake github:zeratax/dotfiles#zeratax@surface
```

## User Config

Edit `modules/base.nix` to change:
- `networking.hostName`
- `time.timeZone`
- `users.users.<name>`

## Niri User Config

Niri reads `~/.config/niri/config.kdl`. Add a niri profile to your dotfiles, or create manually:

```bash
mkdir -p ~/.config/niri
niri validate  # generates default config
```

## Resources

- [NixOS Manual](https://nixos.org/manual/nixos/stable/)
- [nixos-hardware](https://github.com/NixOS/nixos-hardware)
- [linux-surface](https://github.com/linux-surface/linux-surface)
- [niri](https://github.com/YaLTeR/niri)
- [Quickshell](https://quickshell.outfoxxed.me)
- [Disko](https://github.com/nix-community/disko)
