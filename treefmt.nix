{ inputs, ... }:
{
  imports = [ inputs.treefmt-nix.flakeModule ];
  perSystem =
    { pkgs, lib, ... }:
    {
      treefmt = {
        projectRootFile = "LICENSE";
        programs = {
          nixfmt = {
            enable = pkgs.lib.meta.availableOn pkgs.stdenv.buildPlatform pkgs.nixfmt.compiler;
            package = pkgs.nixfmt;
            width = 120;
            # plasma-manager 由 build.fish 从运行时 dconf dump 生成，属机器
            # 本地状态：每次 dump 都可能与本地 nixfmt 的输出有差异，导致
            # `nix build .#checks.*.treefmt` 反复失败。同步方式见 build.fish。
            excludes = [ "modules/home-manager/plasma-rc.nix" ];
          };
          shellcheck.enable = true;
          deno = {
            enable = true;
            excludes = [
              "packages/_sources/*.json"
              # sops 密文（age 块 + MAC）不是常规 YAML/JSON，deno fmt 会
              # 重排版并破坏密文，因此整个 secrets/ 目录都要排除。
              "secrets/*.json"
              "secrets/*.yaml"
            ];
          };
          ruff = {
            check = true;
            format = true;
          };
        };
      };
    };
}
