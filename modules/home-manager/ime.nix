{
  config,
  lib,
  pkgs,
  ...
}:

# Desktop-only (fcitx5/rime input method).
let
  cfg = config.maiko.hm.desktop;

  # KWin 从 kwinrc 的 [Wayland] InputMethod 指向的桌面文件里取 Exec 作为输入法
  # 进程（见 kwin 的 ApplicationWayland::refreshSettings），并且只在进程以信号
  # 退出时才自动重启（NormalExit 不会）。会话重启（例如 rebuild 让
  # plasma-kwin_wayland 单元重启）时，旧 fcitx5 收到 SIGTERM 后可能卡在 rime 的
  # RimeFinalize 里继续占用 org.fcitx.Fcitx5；KWin 随后拉起的 fcitx5 抢名失败
  # （"Unable to request dbus name"）后正常退出，桌面就一直缺少输入法。
  #
  # 这个包装器在 exec fcitx5 之前先处理残留实例；已有能响应的实例时交给官方
  # fcitx5-wayland-launcher，让它接管 KWin 新给的 Wayland socket。
  kwin-launcher = pkgs.writeShellScript "fcitx5-kwin-launcher" ''
    set -u

    fcitx5=/run/current-system/sw/bin/fcitx5
    remote=/run/current-system/sw/bin/fcitx5-remote
    wayland_launcher=/run/current-system/sw/libexec/fcitx5-wayland-launcher

    dbus_send=${lib.getExe' pkgs.dbus "dbus-send"}
    sed=${lib.getExe' pkgs.gnused "sed"}
    timeout=${lib.getExe' pkgs.coreutils "timeout"}
    sleep=${lib.getExe' pkgs.coreutils "sleep"}

    # GetNameOwner 只查询会话总线本身，不会像 fcitx5-remote 那样触发 DBus 激活。
    name_owner() {
      "$dbus_send" --session --reply-timeout=1000 --print-reply \
        --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.GetNameOwner string:org.fcitx.Fcitx5 2>/dev/null \
        | "$sed" -nE 's/.*string "([^"]+)".*/\1/p'
    }

    owner=$(name_owner)

    if [ -n "$owner" ]; then
      # 实例能响应 DBus：交给官方 launcher 接管新的 Wayland 连接。
      if [ -x "$wayland_launcher" ] && "$timeout" 2 "$remote" -q >/dev/null 2>&1; then
        exec "$wayland_launcher" --reopen
      fi

      # 占着名字却不响应：多半是上个会话里卡在 rime 卸载的进程。
      # 先等它自己退出（最多 20 秒），超时再强制结束。
      pid=$("$dbus_send" --session --reply-timeout=1000 --print-reply \
        --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.GetConnectionUnixProcessID string:"$owner" 2>/dev/null \
        | "$sed" -nE 's/.*uint32 ([0-9]+).*/\1/p')

      i=0
      while [ "$i" -lt 40 ]; do
        if [ -n "$pid" ]; then
          kill -0 "$pid" 2>/dev/null || break
        else
          [ -z "$(name_owner)" ] && break
        fi
        "$sleep" 0.5
        i=$((i + 1))
      done

      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill -9 "$pid" 2>/dev/null || true
        i=0
        while [ "$i" -lt 10 ] && kill -0 "$pid" 2>/dev/null; do
          "$sleep" 0.5
          i=$((i + 1))
        done
      fi
    fi

    # KWin 已注入 WAYLAND_SOCKET，fcitx5 以它的子进程身份连接输入法协议。
    exec "$fcitx5"
  '';
in
{
  config = lib.mkIf cfg {
    home.file = {
      "fcitx5/rime/default.custom.yaml" = {
        text = ''
          patch:
            schema_list:
              - schema: double_pinyin
              - schema: luna_pinyin
              - schema: phing_im_tlpa
              - schema: phing_im_poj
              - schema: flypy
              - schema: japanese
        '';
        target = "./.local/share/fcitx5/rime/default.custom.yaml";
      };

      # KWin 的 kwinrc 只记录桌面文件路径，真正的启动命令由它的 Exec 决定。
      ".local/share/applications/fcitx5-kwin-launcher.desktop".text = ''
        [Desktop Entry]
        Type=Application
        Name=Fcitx 5 (KWin launcher)
        Exec=${kwin-launcher}
        Icon=fcitx
        NoDisplay=true
        StartupNotify=false
        X-KDE-Wayland-VirtualKeyboard=true
      '';
    };

    programs.plasma.configFile.kwinrc.Wayland.InputMethod = {
      value = "${config.home.homeDirectory}/.local/share/applications/fcitx5-kwin-launcher.desktop";
      shellExpand = true;
    };
  };
}
