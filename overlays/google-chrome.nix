# Inject NO_AT_BRIDGE=1 into google-chrome to avoid atk-bridge crashes
# while keeping global AT-SPI alive for statue.
_final: _prev: {
  google-chrome = _prev.google-chrome.overrideAttrs (oldAttrs: {
    preFixup = (oldAttrs.preFixup or "") + ''
      makeWrapper $out/bin/google-chrome-stable $out/bin/google-chrome-stable.wrapped \
        --set NO_AT_BRIDGE 1
      mv $out/bin/google-chrome-stable.wrapped $out/bin/google-chrome-stable
    '';
  });
}
