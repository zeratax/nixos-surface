{ config, pkgs, lib, ... }:

let
  smbHost = "192.168.178.155";
  credentialsPath = config.sops.secrets."smb/personal".path;
  mapPath = "/run/autofs/auto.nas";

  cifsOpts = lib.concatStringsSep "," [
    "fstype=cifs"
    "credentials=${credentialsPath}"
    "uid=1000"
    "gid=100"
    "file_mode=0664"
    "dir_mode=0775"
    "vers=3.1.1"           # better session handling than 3.0
    "nobrl"                # required for SQLite — no byte-range locks
    "noperm"               # client trusts uid/gid; skip server perm checks
    "cache=strict"
    "actimeo=600"          # cache attrs 10min — fewer redundant QUERY_PATH_INFO
    "echo_interval=10"     # detect dead server faster than the 60s default
    "iocharset=utf8"
    "_netdev"
  ];

  refreshMap = pkgs.writeShellScript "smb-share-refresh" ''
    set -eu
    HOST="${smbHost}"
    CREDS="${credentialsPath}"
    OUT="${mapPath}"
    SMBCLIENT="${pkgs.samba}/bin/smbclient"
    AWK="${pkgs.gawk}/bin/awk"

    mkdir -p "$(dirname "$OUT")"

    tmp="$(mktemp)"
    if ! "$SMBCLIENT" -L "//$HOST" -A "$CREDS" 2>/dev/null \
        | "$AWK" -v opts='-${cifsOpts}' -v host="$HOST" '
            /^\tSharename/ { in_shares=1; next }
            /^$/           { in_shares=0 }
            in_shares && $2 == "Disk" {
              key=tolower($1)
              gsub(/[^a-z0-9_-]/, "_", key)
              printf "%s %s \"://%s/%s\"\n", key, opts, host, $1
            }
        ' > "$tmp"; then
      echo "smb-share-refresh: smbclient failed; keeping existing map" >&2
      rm -f "$tmp"
      exit 1
    fi

    # Empty result is treated as transient — leave any prior map in place.
    if [ -s "$tmp" ]; then
      mv "$tmp" "$OUT"
    else
      echo "smb-share-refresh: empty share list; keeping existing map" >&2
      rm -f "$tmp"
    fi
  '';
in
{
  boot.supportedFilesystems = [ "cifs" ];

  systemd.services."smb-share-refresh" = {
    description = "Refresh SMB share list for autofs";
    after = [ "sops-install-secrets.service" "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${refreshMap}";
    };
  };

  systemd.timers."smb-share-refresh" = {
    description = "Refresh SMB share list hourly";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "1h";
      Persistent = true;
    };
  };

  # Map file must exist before autofs starts so the master can reference it.
  systemd.services.autofs = {
    after = [ "smb-share-refresh.service" ];
    wants = [ "smb-share-refresh.service" ];
  };

  services.autofs = {
    enable = true;
    autoMaster = ''
      /mnt/nas file:${mapPath} --timeout=600 --ghost
    '';
  };
}
