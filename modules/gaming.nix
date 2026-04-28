# Conditional gaming module — Steam + Proton via CachyOS (chaotic-nyx)
{ config, pkgs, lib, inputs, ... }:

let
  cfg = config.modules.gaming;
in
{
  options.modules.gaming = {
    enable = lib.mkEnableOption "gaming support (Steam, Proton, CachyOS packages)";
  };

  config = lib.mkIf cfg.enable {
    programs.steam = {
      enable = true;
      remotePlay.openFirewall = true;
      dedicatedServer.openFirewall = true;
      protontricks.enable = true;
      extraCompatPackages = [
        inputs.chaotic-nyx.packages.x86_64-linux.proton-cachyos
      ];
    };

    programs.gamemode.enable = true;

    environment.systemPackages = with pkgs; [
      protonup-qt
      mangohud
      inputs.millennium.packages.x86_64-linux.millennium-steam
    ];
  };
}
