# Paseo — agentic development environment (local daemon + desktop, phone and
# web clients). Pair a phone from the daemon: `paseo daemon pair`.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.paseo;
  cfgService = config.services.paseo;
in
{
  # ── programs.paseo — CLI installation ──────────────────────────────────
  options.programs.paseo = {
    enable = lib.mkEnableOption ''
      the Paseo CLI (paseo + paseo-server).
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.paseo;
      description = "The Paseo package to install.";
    };

    # The desktop app is an Electron application, only useful on a machine
    # with a desktop session.
    desktop.enable = lib.mkEnableOption ''
      the Paseo desktop app (Electron).
    '';

    desktopPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.paseo.desktop;
      description = "The Paseo desktop package to install.";
    };
  };

  # ── services.paseo — persistent daemon ────────────────────────────────
  options.services.paseo = {
    enable = lib.mkEnableOption ''
      the Paseo daemon as a systemd user service.
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.paseo;
      description = "The Paseo package to use for the service.";
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra arguments passed to the paseo daemon command.";
    };

    # Addresses the daemon listens on. The first entry is the main listener
    # and must be loopback; the remaining entries are extra TCP listeners
    # (comma-joined into PASEO_LISTEN). Binding elsewhere requires a password
    # (see passwordFile).
    listen = lib.mkOption {
      type = lib.types.nullOr (lib.types.listOf lib.types.str);
      default = null;
      example = [
        "127.0.0.1:6767"
        "100.64.0.2:6767"
      ];
      description = ''
        Address list the daemon listens on. Null keeps the daemon default
        (127.0.0.1:6767, reachable only from this machine). The first entry
        becomes the main listener; later entries are additional listeners.
      '';
    };

    # EnvironmentFile holding PASEO_PASSWORD=..., rendered by sops-nix.
    passwordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/secrets/rendered/paseo-password.env";
      description = ''
        Path to an EnvironmentFile holding the daemon password. Required
        when the daemon listens on a non-loopback address.
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      home.packages = [
        cfg.package
      ]
      ++ lib.optionals cfg.desktop.enable [
        cfg.desktopPackage
      ];
    })

    (lib.mkIf cfgService.enable {
      systemd.user.services.paseo = {
        Unit = {
          Description = "Paseo daemon";
          After = [
            "network.target"
            "gpg-agent.service"
          ];
          Wants = [
            "network.target"
            "gpg-agent.service"
          ];
        };

        Service = {
          Type = "simple";
          # Run via a login shell so the daemon inherits the full NixOS
          # environment (including /run/wrappers/bin for sudo and all
          # home-manager/system profiles).
          ExecStart = ''${pkgs.bash}/bin/bash -lc 'exec ${cfgService.package}/bin/paseo daemon run ${lib.concatStringsSep " " cfgService.extraArgs}' '';
          Restart = "on-failure";
          RestartSec = "5s";
          Environment = [
            # agy (Antigravity CLI) only reads its token file when it detects an
            # SSH session (SSH_CONNECTION/SSH_CLIENT/SSH_TTY); otherwise it looks
            # in the OS keyring, which this systemd user service cannot access.
            # A synthetic SSH marker makes it use the file-based login done in a
            # terminal. See google-antigravity/antigravity-cli#1336.
            "SSH_CONNECTION=127.0.0.1 0 127.0.0.1 22"
          ]
          ++ lib.optionals (cfgService.listen != null) [
            "PASEO_LISTEN=${lib.concatStringsSep "," cfgService.listen}"
          ];
          # The plaintext password only exists at runtime: sops-nix decrypts it
          # and renders it into this EnvironmentFile.
          EnvironmentFile = lib.optionals (cfgService.passwordFile != null) [
            cfgService.passwordFile
          ];
        };

        Install = {
          WantedBy = [ "default.target" ];
        };
      };
    })
  ];
}
