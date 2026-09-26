# Surface Pro 8 IR camera (Windows Hello sensor): ST VD55G0, ACPI SMO55F0.
#
# Kernel side is linux-surface/kernel PR #169 (petm5, "st-vd55g: Genericize
# driver and add VD55G0 support", written for the Surface Pro 9), rebased onto
# linux-surface 6.19.8 in sp8-cameras/ir-6.19.8.patch. That patch is the whole
# diff against vanilla 6.19.8 for the touched directories, so it also carries
# linux-surface's own camera hunks there. Only the affected modules are
# rebuilt out of tree and installed under updates/:
# - vd55g: new sensor driver (VD55G0 register map, firmware patch upload)
# - ipu-bridge: SMO55F0 entry, at 420 MHz instead of the PR's 380 (the
#   Windows driver programs 840 Mbit/s; fildunsky/linux-surface-pro8-cameras)
# - intel-ipu6-isys: PM QoS 300 -> 50 and MIN_WIDTH 2 -> 392 (without them
#   frames tear mid-line with HW_REPORTED_STR2MMIO)
# - intel_skl_int3472_discrete: SMO55F0 supplies vcore/vddio/vana
#
# Userspace: a bridge (sp8-cameras/surface-ir-bridge) turns the 10-bit IR
# stream into a YUYV v4l2loopback node, powering the sensor (and its privacy
# LED) only while something reads it; visage does face auth on that node, as an
# *additional* PAM method: [success=done default=ignore] before pam_unix, so any
# failure (no face, no camera, daemon down, timeout) falls through to the
# password.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  kernel = config.boot.kernelPackages.kernel;
  makeFlags = toString config.boot.kernelPackages.kernelModuleMakeFlags;
  kbuild = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";

  sp8-ir-modules = pkgs.stdenv.mkDerivation {
    pname = "sp8-ir-modules";
    version = "pr169-${kernel.modDirVersion}";

    src = kernel.src;
    unpackPhase = ''
      runHook preUnpack
      tar -xf $src --wildcards \
        '*/drivers/media/pci/intel/*' \
        '*/drivers/platform/x86/intel/int3472/*'
      mv linux-* source
      cd source
      runHook postUnpack
    '';

    patches = [./sp8-cameras/ir-6.19.8.patch];

    nativeBuildInputs = kernel.moduleBuildDependencies;

    buildPhase = ''
      runHook preBuild
      mkdir vd55g bridge
      cp drivers/media/i2c/vd55g.c drivers/media/i2c/vd55g-fw.h vd55g/
      echo 'obj-m += vd55g.o' > vd55g/Kbuild
      cp drivers/media/pci/intel/ipu-bridge.c bridge/
      echo 'obj-m += ipu-bridge.o' > bridge/Kbuild

      # 6.19 caps int3472 supply names at 4 chars + NUL, too short for the
      # VD55G0's "vcore"/"vddio" (probe fails with E2BIG and the IR sensor gets
      # no power); mainline 7.0 raised it to 6. The constant sizes a field of
      # struct int3472_discrete_device, which only the discrete module's own
      # objects use, so raise it in a module-local copy of the shared header.
      ( cd drivers/platform/x86/intel/int3472
        sed 's/^#define GPIO_SUPPLY_NAME_LENGTH\t*5$/#define GPIO_SUPPLY_NAME_LENGTH\t\t\t\t6/' \
          ${kernel.dev}/lib/modules/${kernel.modDirVersion}/source/include/linux/platform_data/x86/int3472.h \
          > int3472-sp8.h
        grep -q 'GPIO_SUPPLY_NAME_LENGTH.*6$' int3472-sp8.h
        sed -i 's|<linux/platform_data/x86/int3472.h>|"int3472-sp8.h"|' \
          discrete.c discrete_quirks.c clk_and_regulator.c led.c )
      for d in vd55g bridge drivers/media/pci/intel/ipu6 drivers/platform/x86/intel/int3472; do
        make ${makeFlags} -C ${kbuild} M=$PWD/$d modules
      done
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm444 -t $out/lib/modules/${kernel.modDirVersion}/updates \
        vd55g/vd55g.ko bridge/ipu-bridge.ko \
        drivers/media/pci/intel/ipu6/intel-ipu6-isys.ko \
        drivers/platform/x86/intel/int3472/intel_skl_int3472_discrete.ko
      runHook postInstall
    '';
  };

  surface-ir-setup = pkgs.writeShellScriptBin "surface-ir-setup" ''
    export PATH=${lib.makeBinPath [pkgs.v4l-utils pkgs.coreutils pkgs.gnugrep]}:$PATH
    exec ${pkgs.bash}/bin/bash ${./sp8-cameras/surface-ir-setup.sh} "$@"
  '';

  surface-ir-bridge = pkgs.writers.writePython3Bin "surface-ir-bridge" {
    libraries = [pkgs.python3Packages.numpy];
    doCheck = false; # vendored upstream script, not flake8-clean
  } (builtins.readFile ./sp8-cameras/surface-ir-bridge);

  # visage's ONNX models, pinned by the SHA-256s in its visage-models crate
  # (instead of `visage setup` downloading them at runtime).
  visage-models = pkgs.linkFarm "visage-models" [
    {
      name = "det_10g.onnx";
      path = pkgs.fetchurl {
        url = "https://huggingface.co/public-data/insightface/resolve/main/models/buffalo_l/det_10g.onnx";
        sha256 = "5838f7fe053675b1c7a08b633df49e7af5495cee0493c7dcf6697200b85b5b91";
      };
    }
    {
      name = "w600k_r50.onnx";
      path = pkgs.fetchurl {
        url = "https://huggingface.co/public-data/insightface/resolve/main/models/buffalo_l/w600k_r50.onnx";
        sha256 = "4c06341c33c2ca1f86781dab0e829f88ad5b64be9fba56e56bc9ebdefc619e43";
      };
    }
  ];

  # Sensor firmware patches, extracted from ST's driver / mainline. The SP8
  # sensor is revision 0x1111 -> vd55g0-cut1.bin.
  vd55g-firmware = pkgs.stdenvNoCC.mkDerivation {
    pname = "vd55g-firmware";
    version = "0-unstable-2026-07-21";
    src = pkgs.fetchFromGitHub {
      owner = "petm5";
      repo = "vd55g-firmware";
      rev = "e519457ec5e379a791a6a28e8dbda03499c75bb7";
      hash = "sha256-z4u4ity8cxXivHAPdG+XFpgA6PZoa7Aea9iL2vd45Gg=";
    };
    dontBuild = true; # its Makefile installs straight into /lib/firmware
    installPhase = "install -Dm444 -t $out/lib/firmware *.bin";
  };
in {
  imports = [inputs.visage.nixosModules.default];

  boot.extraModulePackages = [
    sp8-ir-modules
    config.boot.kernelPackages.v4l2loopback
  ];
  hardware.firmware = [vd55g-firmware];

  # The IR sensor delivers 10-bit mono through the IPU6, which face-auth tools
  # can't consume directly; surface-ir-camera.service converts it into this
  # loopback node, found by card label since /dev/videoN moves between boots.
  boot.kernelModules = ["v4l2loopback"];
  boot.extraModprobeConfig = ''
    options v4l2loopback devices=1 exclusive_caps=1 max_buffers=4 card_label="Surface Camera IR"
  '';
  services.udev.extraRules = ''
    SUBSYSTEM=="video4linux", ATTR{name}=="Surface Camera IR", SYMLINK+="surface-ir-camera"
  '';

  # Keeps a black splash on the loopback node and powers the sensor only while
  # a client has it open (the IR privacy LED is wired to sensor power).
  systemd.services.surface-ir-camera = {
    description = "Surface Pro 8 IR camera bridge (VD55G0 -> v4l2loopback)";
    after = ["systemd-modules-load.service" "systemd-udev-settle.service"];
    wantedBy = ["multi-user.target"];
    path = [pkgs.v4l-utils];
    environment.IR_SETUP = "${surface-ir-setup}/bin/surface-ir-setup";
    serviceConfig = {
      ExecStart = "${surface-ir-bridge}/bin/surface-ir-bridge";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };

  services.visage = {
    enable = true;
    camera = "/dev/surface-ir-camera";
    # visage drives emitters via a UVC extension unit; this sensor sits behind
    # the IPU6 and strobes its illuminator itself (led_mode in the setup script).
    emitter.enable = false;
    # Liveness looks for landmark movement across frames; 3 frames at ~31 fps
    # is only ~100 ms, which the repo found too short (false rejects).
    framesPerVerify = 6;
    # pam_visage gives up after 3 s by default and falls back to the password,
    # which looks exactly like a failed match. A verify measured 2.9 s here.
    pam.timeoutSeconds = 5;
  };
  systemd.tmpfiles.rules = [
    "L+ /var/lib/visage/models/det_10g.onnx - - - - ${visage-models}/det_10g.onnx"
    "L+ /var/lib/visage/models/w600k_r50.onnx - - - - ${visage-models}/w600k_r50.onnx"
  ];
  # The loopback node has no format until the bridge writes its first frame.
  systemd.services.visaged = {
    after = ["surface-ir-camera.service"];
    wants = ["surface-ir-camera.service"];
    serviceConfig.ExecStartPre = "${pkgs.writeShellScript "surface-ir-wait" ''
      for _ in $(seq 30); do
        ${pkgs.v4l-utils}/bin/v4l2-ctl -d /dev/surface-ir-camera --get-fmt-video >/dev/null 2>&1 && exit 0
        sleep 1
      done
      echo "IR loopback has no format yet; starting visaged anyway" >&2
    ''}";
  };

  # visage's module covers sudo and login (and so plasmalogin, which substacks
  # login). Add the lock screen and polkit (admin prompts, KeePassXC quick
  # unlock) the same way: face first, password always as fallback.
  security.pam.services = lib.genAttrs ["kde" "polkit-1"] (_: {
    rules.auth.visage = {
      order = 900;
      control = "[success=done default=ignore]";
      modulePath = "${config.services.visage.package}/lib/security/pam_visage.so";
      settings.timeout = config.services.visage.pam.timeoutSeconds;
    };
  });

  # KeePassXC >= 2.8 Quick Unlock asks polkit for this action (auth_self, i.e.
  # the polkit-1 PAM stack above). polkitd only reads actions from the system
  # profile, and KeePassXC comes from home-manager, so install the policy here.
  environment.systemPackages = [
    (pkgs.writeTextDir "share/polkit-1/actions/org.keepassxc.KeePassXC.policy" ''
      <?xml version="1.0" encoding="utf-8"?>
      <!DOCTYPE policyconfig PUBLIC
       "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
       "http://www.freedesktop.org/standards/PolicyKit/1.0/policyconfig.dtd">
      <policyconfig>
        <vendor>KeePassXC Developers</vendor>
        <icon_name>keepassxc</icon_name>
        <action id="org.keepassxc.KeePassXC.unlockDatabase">
          <description>Quick Unlock for a KeePassXC Database</description>
          <message>Authentication is required to unlock a KeePassXC Database</message>
          <defaults>
            <allow_inactive>no</allow_inactive>
            <allow_active>auth_self</allow_active>
          </defaults>
        </action>
      </policyconfig>
    '')
  ];

  # libcamera also sees the IR sensor (as a second "front camera"); keep it out
  # of PipeWire so video apps can't pick it.
  services.pipewire.wireplumber.extraConfig."20-sp8-hide-ir" = {
    "monitor.libcamera.rules" = [
      {
        matches = [{"device.name" = "~libcamera_device.*CAM3";}];
        actions.update-props."device.disabled" = true;
      }
    ];
  };
}
