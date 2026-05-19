{ config, ... }:
{
  sops = {
    defaultSopsFile = ../secrets/smb-personal;
    defaultSopsFormat = "binary";

    # Decrypt at activation using the user's ssh ed25519 key.
    # sops-nix natively understands ssh-ed25519 keys as age identities.
    age.sshKeyPaths = [ "/home/jonaa/.ssh/id_ed25519" ];

    secrets."smb/personal" = {
      # The decrypted file holds a cifs credentials file (username= / password=).
      # mount.cifs requires it to be readable only by the user that opens it.
      mode = "0400";
      owner = "root";
      group = "root";
    };
  };
}
