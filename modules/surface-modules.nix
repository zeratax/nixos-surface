# Surface Pro 8 touch/keyboard drivers from linux-surface, built out of tree
# against the stock nixpkgs kernel (modules/base.nix) and installed under
# updates/. linux-surface has no 7.x patch set; its 6.19 patches, filtered to
# the driver files, apply to 7.1 with only line offsets:
# - ithc (0006): Intel Touch Host Controller (8086:a0d0), touchscreen + pen
# - hid-multitouch (0010, 0016): Type Cover backlight off on suspend and
#   tablet-mode switch on fold (plus a harmless Laptop Studio 2 hunk)
# - hid-surface (0016): filters the Type Cover's BTN_0 (Fn key) events
#
# Skipped: IPTS (older models; the SP8 uses ITHC), rtc-surface/acpi_tad (nice
# to have), the gpe/button/shutdown/registry/sam-over-hid patches (other
# models), and the Surface Go 3 USB quirk (built-in).
#
# ithc's patch also has one built-in hunk: irq_remapping.c skips MSI source-id
# verification for the THC, whose interrupts arrive with requester ID 01:05.0
# instead of 00:10.6. The firmware force-enables the IOMMU ("DMAR: Intel-IOMMU
# force enabled due to platform opt in", with IRQ remapping), so the check is
# live even though CONFIG_INTEL_IOMMU_DEFAULT_ON is unset. intremap=nosid is
# the mainline equivalent, just global instead of per-device.
{
  config,
  pkgs,
  ...
}: let
  kernel = config.boot.kernelPackages.kernel;
  makeFlags = toString config.boot.kernelPackages.kernelModuleMakeFlags;
  kbuild = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";

  linux-surface-src = pkgs.fetchFromGitHub {
    owner = "linux-surface";
    repo = "linux-surface";
    rev = "bf1921fc63f33d03a007fb38c4f88ff7e7bc1a55";
    hash = "sha256-AV+J1iKpA4PEsX9oVUTGlzGerTWTermia3aJSZxuu/w=";
  };
  patchDir = "${linux-surface-src}/patches/6.19";

  surface-modules = pkgs.stdenv.mkDerivation {
    pname = "surface-modules";
    version = "linux-surface-bf1921f-${kernel.modDirVersion}";

    src = kernel.src;
    unpackPhase = ''
      runHook preUnpack
      tar -xf $src --wildcards \
        '*/drivers/hid/hid-multitouch.c' \
        '*/drivers/hid/hid-ids.h' \
        '*/drivers/hid/hid-haptic.h' \
        '*/drivers/hid/usbhid/usbhid.h'
      mv linux-* source
      cd source
      runHook postUnpack
    '';

    nativeBuildInputs = kernel.moduleBuildDependencies ++ [pkgs.patchutils];

    # Only the driver files; the drivers/hid Kconfig/Makefile wiring is
    # replaced by a Kbuild per driver.
    patchPhase = ''
      runHook prePatch
      filterdiff -i '*/drivers/hid/ithc/*' -x '*/Kconfig' ${patchDir}/0006-ithc.patch | patch -p1
      filterdiff -i '*/drivers/hid/hid-multitouch.c' ${patchDir}/0010-surface-typecover.patch | patch -p1
      filterdiff -i '*/drivers/hid/hid-multitouch.c' -i '*/drivers/hid/hid-surface.c' \
        ${patchDir}/0016-hid-surface.patch | patch -p1
      runHook postPatch
    '';

    buildPhase = ''
      runHook preBuild
      mkdir -p mt/usbhid hidsurface
      cp drivers/hid/hid-multitouch.c drivers/hid/hid-ids.h drivers/hid/hid-haptic.h mt/
      cp drivers/hid/usbhid/usbhid.h mt/usbhid/
      echo 'obj-m += hid-multitouch.o' > mt/Kbuild
      cp drivers/hid/hid-surface.c drivers/hid/hid-ids.h hidsurface/
      echo 'obj-m += hid-surface.o' > hidsurface/Kbuild

      for d in mt hidsurface drivers/hid/ithc; do
        make ${makeFlags} -C ${kbuild} M=$PWD/$d CONFIG_HID_ITHC=m modules
      done
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm444 -t $out/lib/modules/${kernel.modDirVersion}/updates \
        mt/hid-multitouch.ko hidsurface/hid-surface.ko drivers/hid/ithc/ithc.ko
      runHook postInstall
    '';
  };
in {
  boot.extraModulePackages = [surface-modules];

  # Stands in for linux-surface's irq_remapping.c hunk for ithc, see above.
  boot.kernelParams = ["intremap=nosid"];
}
