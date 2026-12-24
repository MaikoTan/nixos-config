{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./agents
    ./magpie.nix
    ./dsh.nix
    ./paseo.nix
  ];

  programs = {
    # https://claude.ai/
    claude-code = {
      enable = true;
      package = pkgs.claude-code;
      enableMcpIntegration = true;
      # settings 交给 Magpie 托管（它需要写 ~/.claude/settings.json）
    };

    # https://github.com/github/copilot-cli
    github-copilot-cli = {
      enable = true;
      enableMcpIntegration = true;
    };

    # https://opencode.ai/
    opencode = {
      enable = true;
      enableMcpIntegration = true;
    };

    # dsh (DeepSeek Agent CLI)    
    dsh = {
      enable = true;
    };

    # Paseo - local daemon + desktop app for remote control from phone
    paseo = {
      enable = true;
      desktop.enable = config.maiko.hm.desktop;
    };
  };

  services = {
    dsh = {
      enable = true;
      profile = "web";
      autoInstallBundles = true;
      # 服务常驻时不需要每次启动都把浏览器拉起来。
      # 这是 web profile app 自己的 flag（dsh --profile web --help 可见，顶层
      # dsh --help 里没有），所以放在 extraArgs 而不是模块默认值里。
      extraArgs = [ "--no-open" ];
    };

    # The Paseo daemon only runs on machines with a desktop session, where it
    # backs the phone remote control.
    paseo = lib.mkIf config.maiko.hm.desktop {
      enable = true;
      # One address per line (comma-joined for the daemon): loopback first
      # (required by the daemon), then the Tailscale and OrayVPN addresses,
      # so the LAN address stays closed off. The password comes from sops.
      listen = [
        "127.0.0.1:6767"
        "100.113.3.26:6767" # tailscale0
        "172.16.0.123:6767" # oray_vnc
      ];
      passwordFile = "/run/secrets/rendered/paseo-password.env";
    };
  };

  home.packages = with pkgs; [
    obscura # Minimal browser for agents
    github-copilot-app
    # Antigravity CLI (agy), discovered by Paseo's antigravity provider.
    google-antigravity-cli
  ];
}
