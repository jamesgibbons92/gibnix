# Diagnostics for the recurring Xid 62 (GPU micro-controller / PMU halt) crashes
# in STALKER 2 and Metro Exodus. ~37 events since 2026-06-19. Never on Windows.
#
# Ruled out so far:
#   - PSU / power transients: crashed with power pinned flat at a 250 W cap.
#   - Thermals: all three crashes with 1 Hz telemetry fired 10-11 C BELOW that
#     session's peak temp (73/74/76 C), on the cooling-down side. 87 C at 100%
#     fan is within Ampere spec anyway (target 83, max op 93, shutdown 98).
#   - Driver: 580.178.04, 595.80/.84/.91.07/.104.02, proprietary AND open.
#   - BAR1 exhaustion (dmaAllocMapping_GM107): no correlation. 29 of 33 crashes
#     had zero of those messages; three sessions logged 90-173 and never crashed.
#
# Standing hypothesis: the PMU halts during the power-state transition when load
# is released, which is why it is ALWAYS a loading screen. Every crash lands
# mid-downclock (P0->P3->P5/P8, memory 9501->5001->810 MHz) within 1-6 s of
# utilisation dropping off a cliff.
#
# So: pin the clocks and keep the card in its max performance state, removing
# the transition entirely. If a session of loading screens survives, the
# mechanism is confirmed; if it still halts at a steady 1900/9501 MHz, this
# theory is dead too and the next lever is GSP (proprietary module +
# NVreg_EnableGpuFirmware=0, since the open module requires GSP).
#
# Set pinClocks = false to revert to stock clock behaviour in one line.
{
  config,
  lib,
  pkgs,
  ...
}: let
  nvidia-smi = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi";
  powerLimitW = 320;
  logFile = "/var/log/nvidia-telemetry.csv";
  fields = "timestamp,power.draw,power.limit,temperature.gpu,clocks.sm,clocks.mem,utilization.gpu,utilization.memory,memory.used,fan.speed,pstate,clocks_event_reasons.active,pcie.link.gen.current,pcie.link.width.current";

  pinClocks = true;
  # Floor well clear of the 210-315 MHz the core fell to before each halt;
  # ceiling capped below max boost: PreferMaximumPerformance otherwise holds
  # full boost clock/voltage even under a frame cap. The floor is what matters.
  gpuClockMin = 1400;
  gpuClockMax = 1800;
  # Pinned flat: the 9501 -> 5001 -> 810 MHz walk means a GDDR6X retrain, driven
  # by the same micro-controller that halts. 9501 is a supported level.
  memClock = 9501;

  # Written by hand rather than via `services.lact.settings`: nixpkgs' YAML
  # writer quotes the numeric curve keys ('40': 0.3) and LACT's parser rejects
  # quoted scalars as integers, which would make the whole config fail to load.
  # It also requires `version` (7 = current, skips migrations that would try to
  # rewrite this read-only file) and `daemon.log_level`, despite the docs.
  # GPU id is from /sys/bus/pci/devices/0000:2d:00.0/{vendor,device,subsystem_*};
  # verify with `lact cli list-gpus` if settings don't seem to apply.
  lactConfig = pkgs.writeText "lact-config.yaml" ''
    version: 7
    daemon:
      log_level: info
      admin_group: wheel
    gpus:
      10DE:2206-10DE:1467-0000:2d:00.0:
        power_cap: ${toString powerLimitW}.0
    ${
      if pinClocks
      then "    power_mizer_mode: PreferMaximumPerformance"
      else "    power_mizer_mode: Auto"
    }
        fan_control_enabled: true
        fan_control_settings:
          mode: curve
          temperature_key: edge
          interval_ms: 500
          curve:
            50: 0.3
            65: 0.45
            75: 0.6
            80: 0.75
            85: 0.9
            88: 1.0
          spindown_delay_ms: 5000
          change_threshold: 2
  '';
in {
  services.lact.enable = true;
  environment.etc."lact/config.yaml".source = lactConfig;
  systemd.services.lactd.restartTriggers = [lactConfig];

  # Clock locks are NVML state, not config, and are lost on module reload, so
  # re-assert after every resume. Deliberately NOT ordered after lactd: upstream
  # lactd.service declares After=multi-user.target, which makes that an ordering
  # cycle and systemd silently drops this unit to break it. No ordering is needed
  # anyway - LACT sets the performance level and fan curve, not NVML clock locks.
  systemd.services.nvidia-pin-clocks = lib.mkIf pinClocks {
    description = "Pin NVIDIA GPU core/memory clocks (Xid 62 P-state test)";
    wantedBy = ["multi-user.target" "post-resume.target"];
    after = ["systemd-modules-load.service" "post-resume.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = [
        "${nvidia-smi} --persistence-mode=1"
        "${nvidia-smi} --lock-gpu-clocks=${toString gpuClockMin},${toString gpuClockMax}"
        "${nvidia-smi} --lock-memory-clocks=${toString memClock},${toString memClock}"
      ];
      # Leave the card as we found it if the unit is stopped.
      ExecStop = [
        "-${nvidia-smi} --reset-gpu-clocks"
        "-${nvidia-smi} --reset-memory-clocks"
      ];
    };
  };

  systemd.services.nvidia-power-limit = {
    description = "Cap NVIDIA GPU power limit to ${toString powerLimitW} W";
    wantedBy = ["multi-user.target" "post-resume.target"];
    after = ["systemd-modules-load.service" "post-resume.target"];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${nvidia-smi} --power-limit=${toString powerLimitW}";
    };
  };

  systemd.services.nvidia-telemetry = {
    description = "Log NVIDIA GPU power/thermal/clock telemetry to ${logFile}";
    wantedBy = ["multi-user.target"];
    after = ["systemd-modules-load.service"];
    serviceConfig = {
      Restart = "always";
      RestartSec = 5;
      ExecStart = pkgs.writeShellScript "nvidia-telemetry" ''
        set -u
        f=${logFile}
        [ -s "$f" ] || echo "${fields}" > "$f"
        while :; do
          ${nvidia-smi} --query-gpu=${fields} --format=csv,noheader >> "$f"
          ${pkgs.coreutils}/bin/sync --data "$f"
          ${pkgs.coreutils}/bin/sleep 1
        done
      '';
    };
  };

  services.logrotate.settings.nvidia-telemetry = {
    files = logFile;
    frequency = "daily";
    rotate = 7;
    compress = true;
    missingok = true;
    notifempty = true;
  };
}
