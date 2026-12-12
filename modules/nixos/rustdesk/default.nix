# RustDesk client for remote desktop access.
#
# Use rustdesk-flutter instead of rustdesk: nixpkgs' `rustdesk` is the sciter UI
# build with only xdotool/libxtst and is X11-only; it cannot capture the screen
# or inject input in a KWin Wayland session. `rustdesk-flutter` uses XDG Desktop
# Portal and PipeWire, which is the usable build for Plasma 6.
#
# Unattended access needs a persistent root service. The GUI's "install service"
# button writes to /usr/lib and /etc/systemd/system and cannot work on NixOS,
# so the unit is declared here. The GUI talks to this service over IPC; the
# permanent password and local ID are owned by the service, so no config file
# is generated declaratively.
#
# For phone access over Tailscale, connect to this machine's tailnet IP and
# trust tailscale0 instead of exposing ports to the public network.
#
# When self-hosted rustdesk-server (hbbs/hbbr) also runs on this machine,
# RustDesk's default direct-access ports (21118/TCP and 21119/UDP) conflict with
# the server. After deployment, move direct access to a separate port:
#   sudo rustdesk --option direct-server Y
#   sudo rustdesk --option direct-access-port 31118
#   sudo systemctl restart rustdesk
# The phone then uses 100.x.x.x:31118 or the Oray IP:31118 for direct access.
# The --server child still binds UDP 21119; hbbr's TCP 21119 is unaffected
# because UDP and TCP are separate.
#
# One-time setup after deployment (as root):
#   rustdesk --get-id                 # Show this machine's ID
#   rustdesk --password '<password>'  # Set the permanent password
# Both commands talk to the root service over IPC and require rustdesk.service
# to be running.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.maiko.rustdesk;
in
{
  options.maiko.rustdesk = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Enable the RustDesk client, so the machine can be reached remotely from
        another device (e.g. a phone over Tailscale).
      '';
    };

    package = lib.mkPackageOption pkgs "rustdesk-flutter" { };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Open RustDesk's own ports to the public network. The recommended way to
        reach this machine is over Tailscale, which works regardless of this
        option.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];

    # The root service owns its local ID and permanent password; the GUI reads
    # and updates them over IPC.
    systemd.services.rustdesk = {
      description = "RustDesk client (unattended access service)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      # The service calls external commands: ps (process enumeration/cleanup),
      # awk, getent, sudo (drop to the login user for --server), and loginctl
      # (seat0 session lookup). NixOS' default service PATH lacks sudo; without
      # it --server never starts.
      path = with pkgs; [
        procps
        gawk
        glibc.bin
        sudo
        shadow
      ];
      serviceConfig = {
        Type = "simple";
        ExecStart = "${cfg.package}/bin/rustdesk --service";
        Restart = "always";
        RestartSec = 5;
        # The root service stores its ID and permanent password under
        # $HOME/.config/rustdesk/. Set HOME explicitly so systemd versions with
        # an empty HOME do not break config lookup.
        Environment = [ "HOME=/root" ];
      };
    };

    networking.firewall = {
      # For Tailscale access, the phone connects directly to this machine's
      # tailnet IP. Trusting tailscale0 is simpler than opening each port and
      # keeps the service off the public network.
      trustedInterfaces = [ "tailscale0" ];

      allowedTCPPorts = lib.mkIf cfg.openFirewall [
        21115
        21116
        21117
        21118
        21119
      ];
      allowedUDPPorts = lib.mkIf cfg.openFirewall [
        21116
        21117
        21118
        21119
      ];
    };
  };
}
