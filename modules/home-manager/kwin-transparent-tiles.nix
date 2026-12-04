# Transparent Tiles：让被当前聚焦窗口覆盖的窗口变全透明，
# 从而可以透过半透明的前台窗口直接看到桌面。
#
# 上游 https://github.com/BucketHeadP65/Transparent-Tiles 只支持 KWin 5，
# 且自 2023 年起不再维护；本目录下的副本以 KWin 6.8.1 为基线移植到
# KWin 6 scripting API。升级 KWin 大版本时需要复核的 API 见 main.js。
{
  config,
  lib,
  ...
}:

{
  config = lib.mkIf config.maiko.hm.desktop {
    # KWin 从 $XDG_DATA_HOME/kwin/scripts/<id> 加载用户脚本
    xdg.dataFile."kwin/scripts/transparenttiles".source = ./kwin-scripts/transparent-tiles;

    # KWin 从 kwinrc 的 [Plugins] 读取脚本启用状态
    programs.plasma.configFile.kwinrc.Plugins.transparenttilesEnabled = true;
  };
}
