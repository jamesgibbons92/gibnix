{pkgs, ...}: {
  programs.ghostty = {
    enable = true;
    enableZshIntegration = true;
    settings = {
      font-size = 10;
      keybind = [
        "ctrl+v=paste_from_clipboard"
      ];
    };
  };
}
