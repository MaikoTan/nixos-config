{
  config,
  ...
}:

{
  # Magpie 的 Web 页面每次启动都会随机生成登录密钥，导致日志里的链接和
  # 浏览器登录态频繁失效。这里从 sops 取出固定密钥，渲染成 systemd
  # EnvironmentFile（MAGPIE_WEB_KEY=... 一行），供 home-manager 的
  # magpie 用户服务读取；读取路径见 modules/home-manager/machine.nix。
  # 更新密钥：sops secrets/magpie.yaml
  sops.secrets.magpieKey = {
    sopsFile = ../../../secrets/magpie.yaml;
    key = "magpie_key";
  };

  # 渲染出的文件由 maiko 的用户服务（systemd --user）读取，必须归 maiko；
  # 上面的原始 secret 保持默认的 root owner 即可。
  sops.templates."magpie-web-key.env" = {
    content = "MAGPIE_WEB_KEY=${config.sops.placeholder.magpieKey}";
    owner = "maiko";
  };
}
