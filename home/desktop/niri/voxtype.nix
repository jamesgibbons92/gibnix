{
  pkgs,
  config,
  lib,
  ...
}: let
  # Vulkan isn't in the binary cache, so this builds locally (~5-15 min)
  voxtype = pkgs.voxtype.override {vulkanSupport = true;};
in {
  config = lib.mkIf (config.desktop.windowManager == "niri") {
    home.packages = [voxtype];

    # Local voice dictation. Niri binds fire on press only, so recording is
    # toggled with Mod+' rather than held (see binds below).
    systemd.user.services.voxtype = {
      Unit = {
        Description = "Voxtype voice-to-text daemon";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
        # Fetch the default model (base.en) on first run; no-op once present
        ExecStartPre = "-${voxtype}/bin/voxtype setup --download --quiet";
        ExecStart = "${voxtype}/bin/voxtype daemon";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    # The nixpkgs build ships no working OSD, so keep a notification open for
    # as long as voxtype is recording or transcribing.
    systemd.user.services.voxtype-indicator = let
      indicator = pkgs.writeShellApplication {
        name = "voxtype-indicator";
        runtimeInputs = [voxtype] ++ (with pkgs; [libnotify glib jq]);
        text = ''
          id=""
          voxtype status --follow --format json | jq --unbuffered -r .class | while read -r state; do
            case "$state" in
              recording | transcribing)
                label="Recording…"
                [ "$state" = transcribing ] && label="Transcribing…"
                id=$(notify-send --print-id --expire-time=0 ''${id:+--replace-id="$id"} \
                  --icon=audio-input-microphone "Voxtype" "$label")
                ;;
              *)
                if [ -n "$id" ]; then
                  gdbus call --session --dest org.freedesktop.Notifications \
                    --object-path /org/freedesktop/Notifications \
                    --method org.freedesktop.Notifications.CloseNotification "$id" >/dev/null
                  id=""
                fi
                ;;
            esac
          done
        '';
      };
    in {
      Unit = {
        Description = "Voxtype recording notification";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target" "voxtype.service"];
      };
      Service = {
        ExecStart = "${indicator}/bin/voxtype-indicator";
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    programs.niri.settings.binds."Mod+Apostrophe".action =
      config.lib.niri.actions.spawn "voxtype" "record" "toggle";
  };
}
