{
  lib,
  stdenvNoCC,
  fetchurl,
  dpkg,
  patchelf,
  makeWrapper,
  python3,
  glibc,
  gcc-unwrapped,
  busybox,
  iproute2,
  writeShellScript,
}:

let
  # busybox udhcpc 的事件脚本：只给 蒲公英虚拟网卡配地址。
  # 不写 /etc/resolv.conf、不加默认路由：DNS/路由由 NixOS 管理，
  # 蒲公英客户端自己会按需添加组网路由。
  udhcpcHook = writeShellScript "pgyvpn-udhcpc-hook" ''
    set -u

    # interface/ip/mask 由 udhcpc 通过环境变量传入。
    case "''${1:-}" in
      bound)
        [ -n "''${ip:-}" ] && [ -n "''${mask:-}" ] || exit 0
        ${iproute2}/bin/ip addr flush dev "$interface" 2>/dev/null || true
        ${iproute2}/bin/ip addr add "$ip/$mask" dev "$interface"
        ${iproute2}/bin/ip link set "$interface" up
        ;;
      renew)
        [ -n "''${ip:-}" ] && [ -n "''${mask:-}" ] || exit 0
        ${iproute2}/bin/ip addr replace "$ip/$mask" dev "$interface"
        ;;
      deconfig)
        ${iproute2}/bin/ip addr flush dev "$interface" 2>/dev/null || true
        ;;
    esac

    exit 0
  '';

  # 官方客户端以 system("dhclient oray_vnc") 获取地址，但 nixpkgs 已移除
  # ISC DHCP。这里用 busybox udhcpc 实现等价行为（已在 tun 上验证）。
  dhclient = writeShellScript "dhclient" ''
    set -u

    iface="''${1:-oray_vnc}"
    # /run/pgyvpn 是只读 store 目录的符号链接，pid 文件要放在可写的 /run/pgy。
    state_dir=/run/pgy
    pidfile="$state_dir/udhcpc-$iface.pid"
    log=/var/log/oray/pgyvpn/dhclient.log

    mkdir -p "$state_dir" "$(dirname "$log")"

    # 同一接口已有存活的 udhcpc 时直接返回，避免重复实例。
    if [ -s "$pidfile" ]; then
      pid="$(cat "$pidfile")"
      if [ -r "/proc/$pid/comm" ] && [ "$(cat "/proc/$pid/comm")" = "udhcpc" ]; then
        exit 0
      fi
    fi

    # -B 请求广播应答（tun 没有硬件地址）；-b 在拿不到租约时转入后台，
    # 保证 system() 调用不会阻塞客户端主流程。
    exec ${busybox}/bin/udhcpc -i "$iface" -s ${udhcpcHook} -p "$pidfile" -B -b -t 10 -T 3 >>"$log" 2>&1
  '';
in

stdenvNoCC.mkDerivation {
  pname = "pgyvpn";
  version = "6.9.0.17608";

  # 官方只提供版本化的直链（路径里的 2549 是文件 id），没有可稳定抓取的
  # 版本索引。升级时从 https://pgy.oray.com/download/ 复制 Linux amd64 的
  # 新链接，改 version/hash 即可。
  src = fetchurl {
    url = "https://pgy.oray.com/softwares/153/download/2549/PgyVisitor-6.9.0-amd64.deb";
    hash = "sha256-OlPhs2Jm9QMcm001wC3xhYNDf+2zhKWOiX3efCrItg0=";
  };

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x $src .
    runHook postUnpack
  '';

  nativeBuildInputs = [
    dpkg
    patchelf
    makeWrapper
    python3
  ];

  # 闭源二进制把 Debian 路径写死了，见 patch-strings.py 的说明。
  postPatch = ''
    python3 ${./patch-strings.py} usr/sbin/pgyvisitor usr/sbin/pgyvpn_svr
  '';

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 usr/sbin/pgystarnet $out/bin/pgystarnet
    install -Dm755 ${dhclient} $out/bin/dhclient
    install -Dm644 etc/oray/pgyvpn/config.ini $out/share/pgyvpn/config.ini
    cp -r usr/share/pgyvpn/res $out/share/pgyvpn/res

    # 不要用 autoPatchelfHook：它会给这些非 PIE 的闭源二进制加 RUNPATH，
    # patchelf 因此重排段布局，运行时直接 SEGV（0x403df0）。
    # 只手工换 interpreter，libstdc++/libgcc 通过 wrapper 的
    # LD_LIBRARY_PATH 提供；glibc 由 interpreter 自身找到。
    for exe in pgyvisitor pgyvpn_svr; do
      install -Dm755 "usr/sbin/$exe" "$out/libexec/pgyvpn/$exe"
      patchelf --set-interpreter ${glibc}/lib/ld-linux-x86-64.so.2 \
        "$out/libexec/pgyvpn/$exe"
      makeWrapper "$out/libexec/pgyvpn/$exe" "$out/bin/$exe" \
        --set LD_LIBRARY_PATH "${gcc-unwrapped.lib}/lib"
    done

    runHook postInstall
  '';

  meta = with lib; {
    description = "PgyVisitor (蒲公英) Linux client for software-defined VPN";
    homepage = "https://pgy.oray.com/";
    license = licenses.unfree;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
    maintainers = with maintainers; [ maikotan ];
  };
}
