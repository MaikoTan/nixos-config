{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.pgyvpn;

  # 闭源客户端会用 system() 调用 pidof/ps/grep/lsb_release 等外部命令，
  # 两个服务都必须给齐，否则 CLI 会直接报 "The system is busy"。
  servicePath = with pkgs; [
    cfg.package
    iptables
    nettools
    procps
    psmisc
    coreutils
    gawk
    gnugrep
    lsb-release
    iproute2
  ];

  # 官方 pgyvpn_monitor 的等价实现：客户端守护进程崩溃、或「已登录但
  # oray_vnc 网卡消失」时重启它。守护进程用 -d 自行 daemonize。
  monitor = pkgs.writeShellScript "pgyvpn-monitor" ''
    set -u

    status_file=/etc/oray/pgyvpn/orayboxvpn_status.dat

    mkdir -p /etc/oray/pgyvpn /var/log/oray/pgyvpn
    if [ ! -e /etc/oray/pgyvpn/config.ini ]; then
      cp ${cfg.package}/share/pgyvpn/config.ini /etc/oray/pgyvpn/config.ini
    fi

    pkill -9 -x pgyvpn_svr 2>/dev/null || true

    check() {
      if [ -f "$status_file" ] && [ "$(cat "$status_file")" = "STATUS:LOG ON" ] \
        && ! ${pkgs.iproute2}/bin/ip link show oray_vnc >/dev/null 2>&1; then
        pkill -9 -x pgyvpn_svr 2>/dev/null || true
      fi

      if ! pidof pgyvpn_svr >/dev/null 2>&1; then
        # 客户端用 /tmp 下的空文件做单例锁；被 SIGKILL 后锁文件会残留，
        # 新进程一直报 "already has a process"。只在无存活进程时清理。
        rm -f /tmp/pgyvpnsvr_mutex /tmp/pgyvpnsvr_rpc_mutex
        ${cfg.package}/bin/pgyvpn_svr -R -A -d --mlink -t \
          -i pgy-api.oray.com -K 255.255.255.255 \
          -p /var/log/oray/pgyvpn_svr \
          -f /etc/oray/pgyvpn/config.ini \
          --logmask 0xFFFFFFF7 --norpceventnotify
      fi
    }

    while true; do
      check
      sleep 30
    done
  '';

  # 用 sops 提供的 UID/密码完成一次登录。密码只通过管道送入 pty，
  # 不进入 argv；pty 的密码回显全部丢弃，不写入 journal。
  login = pkgs.writeShellScript "pgyvpn-login" ''
    set -u

    status_file=/etc/oray/pgyvpn/orayboxvpn_status.dat
    username_file=${lib.escapeShellArg cfg.usernameFile}
    password_file=${lib.escapeShellArg cfg.passwordFile}

    if [ ! -r "$username_file" ] || [ ! -r "$password_file" ]; then
      echo "pgyvpn: 凭据文件不存在，跳过自动登录" >&2
      exit 0
    fi

    username="$(cat "$username_file")"
    password="$(cat "$password_file")"
    if [ -z "$username" ] || [ -z "$password" ] \
      || [ "$username" = "CHANGEME" ] || [ "$password" = "CHANGEME" ]; then
      echo "pgyvpn: 凭据未配置（见 secrets/pgyvpn.yaml），跳过自动登录" >&2
      exit 0
    fi

    # 等 RPC 服务就绪（pgyvisitor 的正常子命令都依赖它）
    i=0
    while [ $i -lt 30 ]; do
      if ${cfg.package}/bin/pgyvisitor showsets >/dev/null 2>&1; then
        break
      fi
      i=$((i + 1))
      sleep 1
    done
    if ! ${cfg.package}/bin/pgyvisitor showsets >/dev/null 2>&1; then
      echo "pgyvpn: RPC 不可用，无法登录" >&2
      exit 1
    fi

    # 本地 token 已完成自动登录时不再重复输入密码
    i=0
    while [ $i -lt 15 ]; do
      if [ -f "$status_file" ] && [ "$(cat "$status_file")" = "STATUS:LOG ON" ]; then
        echo "pgyvpn: 已自动登录"
        exit 0
      fi
      i=$((i + 1))
      sleep 1
    done

    # 登录成功后让后续开机走客户端自身的自动登录
    ${cfg.package}/bin/pgyvisitor autologin -y >/dev/null 2>&1 || true

    pgyvpn_login_user="$username"
    export pgyvpn_login_user
    printf '%s\n' "$password" | \
      ${pkgs.util-linux}/bin/script -qec 'exec ${cfg.package}/bin/pgyvisitor login -u "$pgyvpn_login_user"' /dev/null \
      >/dev/null 2>&1

    i=0
    while [ $i -lt 15 ]; do
      if [ -f "$status_file" ] && [ "$(cat "$status_file")" = "STATUS:LOG ON" ]; then
        echo "pgyvpn: 登录成功"
        exit 0
      fi
      i=$((i + 1))
      sleep 1
    done

    echo "pgyvpn: 登录未完成，请查看 /var/log/oray/pgyvpn 与 journal" >&2
    exit 1
  '';
in

{
  options.services.pgyvpn = {
    enable = lib.mkEnableOption "蒲公英客户端（软件定义 VPN）";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../../../packages/pgyvpn { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../../../packages/pgyvpn { }";
      description = "pgyvpn 包";
    };

    usernameFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        UID/用户名所在文件路径（运行时路径，通常指向 sops-nix secret）。
        与 passwordFile 同时设置时，开机自动完成一次登录。
      '';
    };

    passwordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "密码所在文件路径（运行时路径，通常指向 sops-nix secret）。";
    };

    logOwner = lib.mkOption {
      type = lib.types.str;
      default = "root";
      description = ''
        /var/log/oray/pgyvpn 的所有者。设为需要直接运行 pgyvisitor 的普通
        用户，否则该用户的 CLI 无法写入日志（非 root 运行 CLI 仍可用）。
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = (cfg.usernameFile == null) == (cfg.passwordFile == null);
        message = "services.pgyvpn: usernameFile 与 passwordFile 必须同时设置或同时留空。";
      }
    ];

    boot.kernelModules = [ "tun" ];

    # 组网成员之间互相访问时，不要被 NixOS 防火墙拦截。
    networking.firewall.trustedInterfaces = [ "oray_vnc" ];

    systemd = {
      # 闭源二进制被 patch 到 /run 下的固定路径（见 packages/pgyvpn/default.nix）。
      tmpfiles.rules = [
        "d /run/pgy 0755 root root -"
        "L+ /run/pgyvpn - - - - ${cfg.package}/share/pgyvpn"
        "L+ /run/pgy/starnet - - - - ${cfg.package}/bin/pgystarnet"
        "d /etc/oray/pgyvpn 0755 root root -"
        "d /var/log/oray/pgyvpn 0755 ${cfg.logOwner} root -"
      ];

      services = {
        pgyvpn = {
          description = "PgyVisitor VPN client";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network.target"
            "systemd-tmpfiles-setup.service"
          ];
          path = servicePath;
          serviceConfig = {
            Type = "simple";
            ExecStart = monitor;
            Restart = "always";
            RestartSec = 30;
            KillMode = "control-group";
          };
        };

        # 只在配置了 sops 凭据时启用自动登录。失败不自动重试，避免密码错误
        # 时反复请求云端；需要时手动 systemctl start pgyvpn-login。
        pgyvpn-login = lib.mkIf (cfg.usernameFile != null) {
          description = "PgyVisitor login with sops-managed credentials";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "pgyvpn.service"
          ];
          requires = [ "pgyvpn.service" ];
          path = servicePath;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = login;
          };
        };
      };
    };
  };
}
