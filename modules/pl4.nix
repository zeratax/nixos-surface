# The firmware boots with PL4 (the RAPL peak_power constraint) at 15 W, which
# pins the CPU at ~400-900 MHz even on AC; the iGPU reports it as
# /sys/class/drm/card1/gt/gt0/throttle_reason_pl4 = 1. Raised to 64 W the CPU
# boosts to 3.8 GHz again. A loop instead of a oneshot so resume, AC
# plug/unplug and any later firmware rewrite are covered without extra hooks.
#
# Lower on battery: the pack is worn (~800 cycles, 80 % capacity) and sags
# below its nominal voltage under modest load, so a high peak current could
# brown it out.
{pkgs, ...}: let
  acWatts = 64;
  batteryWatts = 35;

  pl4-guard = pkgs.writeShellScript "pl4-guard" ''
    zone=/sys/class/powercap/intel-rapl:0
    limit=
    for name in "$zone"/constraint_*_name; do
      if [ "$(cat "$name")" = peak_power ]; then
        limit=''${name%_name}_power_limit_uw
      fi
    done
    if [ -z "$limit" ]; then
      echo "no peak_power constraint in $zone" >&2
      exit 1
    fi

    while :; do
      if [ "$(cat /sys/class/power_supply/ADP1/online 2>/dev/null)" = 1 ]; then
        watts=${toString acWatts}
      else
        watts=${toString batteryWatts}
      fi
      current=$(cat "$limit")
      if [ "$current" != $((watts * 1000000)) ]; then
        echo "PL4 $((current / 1000000)) W -> $watts W"
        echo $((watts * 1000000)) > "$limit"
      fi
      sleep 10
    done
  '';
in {
  systemd.services.pl4-guard = {
    description = "Keep the CPU PL4 peak power limit above the firmware's 15 W";
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      ExecStart = pl4-guard;
      Restart = "on-failure";
      RestartSec = 30;
    };
  };
}
