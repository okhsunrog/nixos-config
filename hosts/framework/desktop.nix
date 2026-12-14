{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ../../modules/plasma-login-auth.nix ];
  config = lib.mkMerge [
    {
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
      };
      security.rtkit.enable = true;
      # The voice helper bundles ALSA and drops ALSA_* overrides. Its parser
      # needs single-library plugin paths instead of NixOS's multiarch libs.
      # Keep the CLI outside bubblewrap so sudo works in its child processes.
      # https://github.com/openai/codex/issues/61732
      environment.etc."alsa/fhs".source = pkgs.runCommand "alsa-fhs" { } ''
        mkdir "$out"
        ln -s ${pkgs.alsa-lib}/share/alsa/*/ "$out/"
        substitute ${pkgs.alsa-lib}/share/alsa/alsa.conf "$out/alsa.conf" \
          --replace-fail '"/etc/alsa/conf.d"' \
            '"/etc/alsa/conf.d/50-pipewire.conf" "/etc/alsa/conf.d/99-pipewire-default.conf"'
        for type in pcm ctl; do
          printf '%s_type.pipewire.lib "%s/libasound_module_%s_pipewire.so"\n' \
            "$type" "${config.services.pipewire.package}/lib/alsa-lib" "$type" >> "$out/alsa.conf"
        done
      '';
      systemd.tmpfiles.rules = [ "L /usr/share/alsa - - - - /etc/alsa/fhs" ];
      hardware.bluetooth.enable = true;
      services.xserver.xkb = {
        layout = "us,ru";
        options = "grp:caps_toggle,terminate:ctrl_alt_bksp";
      };
    }
    (lib.mkIf (config.framework.environments.current == "kde") {
      services.desktopManager.plasma6.enable = true;
      services.displayManager.plasma-login-manager.enable = true;
      services.displayManager.defaultSession = "plasma";
      environment.systemPackages = with pkgs; [
        kdePackages.konsole
        kdePackages.dolphin
      ];
    })
  ];
}
