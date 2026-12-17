# Upgrade Paseo beyond the version shipped in nixpkgs.
#
# nixpkgs currently carries 0.12.0, while the mobile app requires a newer
# daemon for push notifications. Recent Paseo releases ship their own Nix
# packaging under nix/ in the source tree, which is reused here instead of
# patching the outdated nixpkgs definition (the old one misses the
# postinstall patches the web bundle depends on).
_final: _prev:
let
  version = "0.21.5";

  src = _final.fetchFromGitHub {
    owner = "getpaseo";
    repo = "paseo";
    tag = "v${version}";
    hash = "sha256-O6hag4+NOuojLfLJRrsfEHB1w5drHLS7buCqeFNIKS0=";
  };

  paseoBase = _final.callPackage "${src}/nix/package.nix" {
    npmDepsHash = "sha256-XFfUK47cflEOU/ElTILPZWiklsyQV9LRmMiLLzV/JJM=";
  };

  desktop = _final.callPackage "${src}/nix/desktop-package.nix" {
    electron = _final.electron_44;
    buildVersion = version;
    paseo = paseoBase;
  };
in
{
  paseo = paseoBase.overrideAttrs (old: {
    passthru = (old.passthru or { }) // {
      inherit desktop;
    };
  });
}
