{opencode, ...}: {
  imports = [
    ../core
    ../dev
    ../desktop
  ];

  desktop.windowManager = "niri";
  desktop.keyboardLayout = "gb";
  desktop.gaming.enable = true;
  programs.niri.settings.outputs = {
    # LG ultrawide (2560x1080), landscape, left of the main DP-2 display
    "HDMI-A-1" = {
      position.x = -2560;
      position.y = 0;
    };
  };
}
