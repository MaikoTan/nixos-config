{
  inputs,
  ...
}:

{
  imports = [
    # Import common configuration from nixos
    inputs.nixos-hardware.nixosModules.common-cpu-intel

    # Disk layout, see ./disk.nix
    inputs.disko.nixosModules.default
    ./disk.nix

    ./hardware.nix
    # company-specific capability modules
    ./network.nix
    ./services.nix
    ./github-runners.nix
    ../../modules/nixos/networking/pgyvpn/default.nix
    ../../profiles/desktop.nix
    ../../modules/nixos/rustdesk/default.nix
  ];

  # RustDesk client: allow phone access over Tailscale.
  maiko.rustdesk.enable = true;

  # Set your time zone.
  time.timeZone = "Asia/Shanghai";

  # TODO: Fix GTK4 apps rendering issue with Intel UHD 630
  environment.sessionVariables = {
    GSK_RENDERER = "gl";
  };
}
