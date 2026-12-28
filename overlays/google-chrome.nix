# Inject NO_AT_BRIDGE=1 into google-chrome to avoid atk-bridge crashes
# while keeping global AT-SPI alive for statue.
_final: _prev: {
  google-chrome = _prev.google-chrome.overrideAttrs (oldAttrs: {
    # 必须用 wrapProgram：手工 makeWrapper 到 $out/bin/google-chrome-stable.wrapped
    # 再 mv 回去时，wrapper 里写死的目标就是 $out/bin/google-chrome-stable 本身，
    # 会 exec 自己形成死循环（chrome 一启动就卡住）。
    preFixup = (oldAttrs.preFixup or "") + ''
      wrapProgram $out/bin/google-chrome-stable --set NO_AT_BRIDGE 1
    '';
  });
}
