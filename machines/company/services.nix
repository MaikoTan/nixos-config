{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:

let
  # randamu 下载目录依赖 maiko 的 home 目录，从 users 配置取值，避免硬编码
  maikoHome = config.users.users.maiko.home;
in
{
  imports = [
    inputs.randamu.nixosModules.default
  ];

  services = {
    power-profiles-daemon.enable = false;
    scx-loader = {
      enable = true;
      config.default_sched = "scx_bpfland";
    };
    zerotierone = {
      enable = true;
    };
    tailscale = {
      enable = true;
    };
    # Self-host RustDesk signal/relay servers. Clients point their ID server
    # at this machine's Tailscale or Oray_vnc (蒲公英) IP to avoid the official
    # public servers. openFirewall stays false; tailscale0 is trusted by
    # maiko.rustdesk and oray_vnc by services.pgyvpn, so both tunnels can reach
    # the service ports.
    #
    # Only the Oray address is advertised as relayHosts. hbbs passes the address
    # to the controlling client verbatim. Tailscale controllers are on the same
    # tailnet as the controlled machine, so hole punching succeeds and no relay
    # is needed. Oray controllers cannot use the controlled machine's tailnet
    # address, so they must relay through an Oray-reachable address. hbbs and
    # hbbr listen on 0.0.0.0, so this machine can reach 172.16.0.123 itself.
    # Update this if Oray reassigns the IP.
    rustdesk-server = {
      enable = true;
      openFirewall = false;
      signal.relayHosts = [ "172.16.0.123" ];
    };
    pgyvpn = {
      enable = true;
      usernameFile = config.sops.secrets.pgyvpnUsername.path;
      passwordFile = config.sops.secrets.pgyvpnPassword.path;
      # CLI 以 maiko 身份运行时需要能写 /var/log/oray/pgyvpn
      logOwner = "maiko";
    };
    # Remote desktop is provided by maiko.remote-desktop (KRDP) in
    # profiles/desktop.nix. Do not enable services.gnome.gnome-remote-desktop
    # here: GNOME's remote desktop competes with KRDP for port 3389, and the
    # GNOME implementation does not support a Wayland session.
    getty.autologinUser = null;
    samba = {
      # package = pkgs.samba4Full; # Full featured samba with AD support break the Python bindings
      usershares.enable = true;
      enable = true;
      openFirewall = true;

      settings = {
        maikoHome = {
          path = "/home/maiko";
          comment = "Maiko's Home Folder";
          browseable = true;
          "read only" = false;
          "guest ok" = false;
          "valid users" = [ "maiko" ];
          "create mask" = "0644";
          "directory mask" = "0755";
        };
      };
    };
    samba-wsdd = {
      enable = true;
      openFirewall = true;
    };
    avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
    };
    printing = {
      enable = true;
      drivers = with pkgs; [
        cups-filters
        cups-browsed
      ];
    };
    randamu = {
      enable = true;
      # 服务以 maiko 身份运行，直接下载到其 Pictures 目录
      user = "maiko";
      group = "users";
      createUser = false;
      imagesDir = "${maikoHome}/Pictures/pixiv";
      stateDir = "${maikoHome}/.local/state/randamu";
      refreshTokenFile = config.sops.secrets.pixivRefreshToken.path;
      settings = {
        sources = [
          {
            type = "bookmarks";
            restrict = "public";
            limit = 100;
          }
          {
            type = "bookmarks";
            restrict = "private";
            limit = 100;
          }
          {
            type = "recommended";
            limit = 100;
          }
        ];
        skip_ai = true;
        skip_r18 = false;
        skip_r18g = true;
        blacklist_tags = [
          "漫画"
          "講座"
          "描き方"
          "MMD"
          "3D"
          "3Dカスタム少女"
        ];
      };
    };
  };

  # ZeroTier's default MTU is 2800, which causes issues on Windows side. Set it to 1280 to be safe.
  # This systemd.network config name is taken from nixpkgs, see
  # https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/services/networking/zerotierone.nix
  systemd = {
    network.links."50-zerotier".linkConfig.MTUBytes = 1280;

    services = {
      zerotierone = {
        preStart = lib.mkAfter ''
          if [ -f "${config.sops.secrets.zerotierNetworks.path}" ]; then
            for netid in $(cat "${config.sops.secrets.zerotierNetworks.path}"); do
              touch "/var/lib/zerotier-one/networks.d/$netid.conf"
            done
          fi
        '';
      };

      # nix build processes all live in the /system.slice/nix-daemon.service
      # cgroup (daemon mode; "nix store ping" reports Store URL: daemon). Cap
      # that cgroup's memory: above MemoryHigh the kernel reclaims and throttles
      # instead of killing, above MemoryMax only that cgroup gets OOM-killed -- a
      # build dies instead of the whole user.slice freezing.
      #
      # nix.conf has cores=0 max-jobs=auto, so six parallel builders each
      # believe they may use all six cores and starve the interactive session.
      # Split-half weights (systemd default is 100 for services and slices
      # alike) let Chrome/KWin win CPU and IO scheduling without capping
      # build parallelism; the memory caps above bound how much they can
      # hold while they run.
      nix-daemon.serviceConfig = {
        MemoryHigh = "6G";
        MemoryMax = "10G";
        CPUWeight = 50;
        IOWeight = 50;
      };
    };

    # systemd-oomd never fired here: swap-based killing stays off because
    # ManagedOOMSwap remains "auto", and 80% memory pressure sustained for 30s
    # was never reached before the kernel's global OOM took over. When it does
    # fire it kills an entire descendant cgroup, which can be a whole VSCode
    # window scope. hardware.nix's earlyoom covers the same ground with a much
    # narrower target, so oomd is disabled.
    oomd.enable = false;
  };

  sops.secrets = {
    zerotierNetworks = {
      sopsFile = ../../secrets/network_bridges.yaml;
      key = "zerotier/networks";
    };

    # randamu 的 pixiv refresh token，通过 systemd LoadCredential 注入服务
    pixivRefreshToken = {
      sopsFile = ../../secrets/randamu.yaml;
      key = "pixiv_refresh_token";
    };

    # 蒲公英组网成员的 UID/密码，用于开机自动登录；用
    # `sops secrets/pgyvpn.yaml` 填写（默认值是 CHANGEME，登录服务会跳过）。
    pgyvpnUsername = {
      sopsFile = ../../secrets/pgyvpn.yaml;
      key = "username";
    };
    pgyvpnPassword = {
      sopsFile = ../../secrets/pgyvpn.yaml;
      key = "password";
    };
  };

  users.users.maiko.extraGroups = [
    "samba"
    "video"
    "shadow"
  ];
}
