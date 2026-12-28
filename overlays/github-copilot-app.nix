# Override the github-copilot-app version with the nvfetcher-managed release.
# Only `version` and `src` are replaced; the rest of the build logic is inherited
# from the upstream nixpkgs definition, so there is no need to maintain a
# full package definition here.
# Update: `nix run nixpkgs#nvfetcher -c packages/github-copilot-app/nvfetcher.toml`
final: prev:
let
  sources = import ../packages/_sources/generated.nix {
    inherit (final)
      fetchgit
      fetchurl
      fetchFromGitHub
      dockerTools
      ;
  };
  pkg = sources.github-copilot-app;

  # Keep the same OpenSSL version as the upstream nixpkgs buildInputs.
  # Note: openssl is a multi-output package with "bin" listed first, so the
  # default output is "bin" -- the runtime libraries live in ".out" and must be
  # referenced explicitly.
  openssl = final.openssl_3_5.out;
in
{
  github-copilot-app = prev.github-copilot-app.overrideAttrs (oldAttrs: {
    inherit (pkg) version src;

    # 新版 deb 的 native-plugins 里新增了
    # libgithub_app_linux_pulse_plugin.so，它依赖 libpulse.so.0 与
    # libpulse-simple.so.0；上游 buildInputs 没有脉冲库，autoPatchelfHook
    # 会因缺少依赖而失败，这里补上。
    buildInputs = (oldAttrs.buildInputs or [ ]) ++ [ final.libpulseaudio ];

    # Mitigate WebKit rendering stalls: the app overwrites the WEBKIT_*
    # variables with setenv() on startup, which forces WebKit back to
    # software rendering (HeadedCompositor spinning, CPU pinned at 100%).
    # Injecting the variables through the gapps C wrapper makes the app see
    # them as already set and keep them (apply_environment_overrides), so the
    # hardware accelerated path is preserved.
    #
    # All three variables must be exactly "0":
    #   WEBKIT_DISABLE_DMABUF_RENDERER=0        any other value disables the whole acceleration
    #   WEBKIT_DMABUF_RENDERER_FORCE_SHM=0      any other value drops the Hardware transfer mode
    #   WEBKIT_DISABLE_COMPOSITING_MODE=0       any other value disables accelerated compositing
    #
    # Also inject GST_PLUGIN_PATH so WebKitWebProcess can find GStreamer
    # audio plugins (pulseaudio, pipewire, alsa). Without them,
    # MediaPlayerPrivateGStreamer::createAudioSink aborts with SIGABRT.
    preFixup = (oldAttrs.preFixup or "") + ''
      gappsWrapperArgs+=(
        --set WEBKIT_DISABLE_DMABUF_RENDERER 0
        --set WEBKIT_DMABUF_RENDERER_FORCE_SHM 0
        --set WEBKIT_DISABLE_COMPOSITING_MODE 0
        --set GST_PLUGIN_PATH /nix/store/4wcvpxq1gqy0fwyygwyzg4jxj7lsl0wr-gst-plugins-good-1.28.7/lib/gstreamer-1.0:/nix/store/90a5m7w1mjg6sh7g82dx34dnypn1476q-gst-plugins-base-1.28.7/lib/gstreamer-1.0:/nix/store/dsa4ky2h1m6khl1hf0g1vvl4bvx4hxg8-pipewire-1.6.9/lib/gstreamer-1.0
      )

      # 1.1.35 起 libfoundry_local.so 的 DT_NEEDED 登记为
      # libonnxruntime.so.1，但 deb 内只提供无 SONAME 的
      # libonnxruntime.so，auto-patchelf 会因找不到依赖而失败。
      # 在 fixup 阶段前补一个 soname 软链。
      # 上游修好后若自带 .so.1，ln -sf 会覆盖成指向同一文件的链接，仍然正确。
      onnxDir="$out/lib/GitHub Copilot"
      if [ -e "$onnxDir/libonnxruntime.so" ]; then
        ln -sf libonnxruntime.so "$onnxDir/libonnxruntime.so.1"
      fi
    '';

    # Fix the crash caused by an abort during initialisation of the voice
    # transcription component (Microsoft AI Foundry Local).
    #
    # Root cause: Microsoft.AI.Foundry.Local.Core.so is a .NET NativeAOT
    # binary whose System.Security.Cryptography.Native apibridge probes for a
    # usable OpenSSL by dlopen()ing the bare sonames "libssl.so.3",
    # "libssl.so.1.1", ... in turn. The RUNPATH of that .so is
    # "15814ORIGIN:$ORIGIN", and autoPatchelfHook never adds the openssl from
    # buildInputs to it -- a dlopen() of a bare soname does not go through
    # DT_NEEDED resolution, so the probe always fails. The result is
    # fwrite(stderr, "No usable version of libssl was found") followed by
    # abort(), which kills the whole app process with SIGABRT (core-dump).
    #
    # Fix: rely on $ORIGIN and place the OpenSSL runtime libraries next to
    # that .so, so dlopen("libssl.so.3") resolves in place.
    # libcrypto.so.3 is copied as well because it is a DT_NEEDED entry of
    # libssl.so.3 and would otherwise not be found from the app directory.
    postFixup = (oldAttrs.postFixup or "") + ''
      foundryDir="$out/lib/GitHub Copilot"
      if [ -d "$foundryDir" ]; then
        cp -a ${openssl}/lib/libssl.so.3 "$foundryDir/libssl.so.3"
        cp -a ${openssl}/lib/libcrypto.so.3 "$foundryDir/libcrypto.so.3"
        chmod u+w "$foundryDir/libssl.so.3" "$foundryDir/libcrypto.so.3"
      fi
    '';
  });
}
