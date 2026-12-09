{
  osConfig,
  lib,
  ...
}:
{
  config = lib.mkIf osConfig.modules.zed.enable {
    programs.zed-editor = {
      enable = true;
      package = lib.mkIf (!osConfig.modules.zed.installEditor) null;
    };
  };
}
