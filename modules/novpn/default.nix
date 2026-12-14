{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.novpn;
  uid = config.users.users.${cfg.user}.uid;
  cgroup = "user.slice/user-${toString uid}.slice/user@${toString uid}.service/novpn.slice";
  rules = pkgs.writeText "novpn.nft" ''
    table inet novpn
    delete table inet novpn
    table inet novpn {
      chain output {
        type route hook output priority mangle; policy accept;
        socket cgroupv2 level 4 "${cgroup}" counter meta mark set 0xca6c
      }
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        meta mark 0xca6c oifname != "lo" counter masquerade
      }
    }
  '';
  refresh = pkgs.writeShellApplication {
    name = "novpn-refresh";
    runtimeInputs = [
      pkgs.iproute2
      pkgs.jq
      pkgs.nftables
      pkgs.util-linux
      pkgs.networkmanager
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = builtins.replaceStrings [ "@cgroup@" "@rules@" ] [ cgroup (toString rules) ] (
      builtins.readFile ./refresh.sh
    );
  };
  directDns = pkgs.writeShellApplication {
    name = "novpn-direct-dns";
    runtimeInputs = [ pkgs.bubblewrap ];
    text =
      builtins.replaceStrings
        [ "@nsswitch@" ]
        [
          (toString (
            pkgs.writeText "novpn-nsswitch.conf" ''
              passwd: files systemd
              group: files systemd
              hosts: files dns
              networks: files
              services: files
              protocols: files
            ''
          ))
        ]
        (builtins.readFile ./direct-dns.sh);
  };
  yandex = "${config.users.users.${cfg.user}.home}/.nix-profile/libexec/yandex";
  yandexProfile = "${config.users.users.${cfg.user}.home}/.config/yandex-browser-novpn";
  widevineHint = pkgs.writeText "yandex-widevine.json" (
    builtins.toJSON { Path = "${pkgs.widevine-cdm}/share/google/chrome/WidevineCdm"; }
  );
  browserSession = pkgs.writeShellApplication {
    name = "novpn-browser-session";
    runtimeInputs = [
      config.systemd.package
      pkgs.xdg-dbus-proxy
      pkgs.coreutils
    ];
    text = builtins.readFile ./browser-session.sh;
  };
  yandexLauncher = pkgs.writeShellApplication {
    name = "novpn-yandex";
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
      pkgs.util-linux
      pkgs.jq
    ];
    text = ''
      export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
      # Linux Yandex loads Widevine through the profile hint, not the bundled directory.
      # Retain downloaded components; refresh our fallback when its store path changes.
      cdm_dir="${yandexProfile}/WidevineCdm"
      cdm_hint="$cdm_dir/latest-component-updated-widevine-cdm"
      cdm_path=$(jq -er '.Path | select(type == "string")' "$cdm_hint" 2>/dev/null || true)
      if [[ "$cdm_path" == /nix/store/* || ! -f "$cdm_path/manifest.json" || \
            ! -f "$cdm_path/_platform_specific/linux_x64/libwidevinecdm.so" ]]; then
        mkdir -p "$cdm_dir"
        hint_tmp=$(mktemp "$cdm_dir/.widevine-hint.XXXXXX")
        cp ${widevineHint} "$hint_tmp"
        mv -f "$hint_tmp" "$cdm_hint"
      fi
      systemctl --user start novpn-anchor.service
      /run/wrappers/bin/sudo -n ${config.systemd.package}/bin/systemctl restart novpn-firewall.service
      session=()
      for var in DISPLAY WAYLAND_DISPLAY XAUTHORITY XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS; do
        if [[ -v "$var" ]]; then session+=(--setenv="$var"); fi
      done
      # Each activation enters the slice, including requests to an existing window.
      exec systemd-run --user --expand-environment=no --slice=novpn.slice --unit="yandex-novpn-$(uuidgen)" \
        --collect --service-type=exec "''${session[@]}" \
        ${pkgs.coreutils}/bin/env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
        -u http_proxy -u https_proxy -u all_proxy \
        CHROME_WRAPPER=/run/current-system/sw/bin/novpn-yandex \
        CHROME_DESKTOP=yandex-browser.desktop CHROME_VERSION_EXTRA=stable \
        ${lib.getExe browserSession} ${lib.getExe directDns} ${yandex}/bin/yandex-browser-unwrapped \
        --user-data-dir="${yandexProfile}" \
        --disable-features=TouchpadOverscrollHistoryNavigation \
        --no-proxy-server "$@"
    '';
  };
  launcher = pkgs.writeShellApplication {
    name = "novpn-ff";
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = ''
      export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
      systemctl --user start novpn-anchor.service
      # Resolve the current cgroup inode before the browser creates any socket.
      /run/wrappers/bin/sudo ${config.systemd.package}/bin/systemctl restart novpn-firewall.service
      if systemctl --user is-active --quiet firefox-novpn.service; then
        echo 'Firefox novpn is already running.'
        exit 0
      fi
      systemctl --user reset-failed firefox-novpn.service 2>/dev/null || true
      exec systemd-run --user --slice=novpn.slice --unit=firefox-novpn --collect \
        ${pkgs.coreutils}/bin/env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
        -u http_proxy -u https_proxy -u all_proxy \
        ${pkgs.firefox}/bin/firefox --no-remote -P novpn "$@"
    '';
  };
in
{
  options.services.novpn = {
    enable = lib.mkEnableOption "applications routed outside personal and corporate VPNs";
    user = lib.mkOption { type = lib.types.str; };
    yandex.enable = lib.mkEnableOption "Yandex Browser with direct routing and uplink DNS";
  };
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = uid != null;
        message = "services.novpn.user must have a fixed numeric uid";
      }
    ];
    environment.systemPackages = [
      launcher
      directDns
      browserSession
    ]
    ++ lib.optionals cfg.yandex.enable [
      yandexLauncher
      (pkgs.makeDesktopItem {
        name = "yandex-browser";
        desktopName = "Yandex Browser (No VPN)";
        genericName = "Web Browser";
        comment = "Direct connection with Wi-Fi / physical uplink DNS";
        exec = "${lib.getExe yandexLauncher} %U";
        icon = "${yandex}/lib/yandex-browser/product_logo_128.png";
        startupWMClass = "yandex-browser";
        categories = [
          "Network"
          "WebBrowser"
        ];
        mimeTypes = [
          "text/html"
          "x-scheme-handler/http"
          "x-scheme-handler/https"
          "x-scheme-handler/yabrowser"
        ];
        extraConfig."Name[ru]" = "Яндекс Браузер (без VPN)";
        actions = {
          new-window = {
            name = "New Window";
            exec = "${lib.getExe yandexLauncher} --new-window %U";
          };
          new-private-window = {
            name = "New Incognito Window";
            exec = "${lib.getExe yandexLauncher} --incognito %U";
          };
        };
      })
    ];
    environment.etc."opt/yandex/browser/policies/managed/novpn.json" = lib.mkIf cfg.yandex.enable {
      text = builtins.toJSON {
        DnsOverHttpsMode = "off";
        ProxyMode = "direct";
        BackgroundModeEnabled = false;
      };
    };
    systemd.tmpfiles.rules = [ "d /run/novpn 0755 root root -" ];
    systemd.services.novpn-firewall = {
      description = "Direct network access for novpn.slice";
      # Every desktop activation refreshes the cgroup match; rapid URL opens
      # must not exhaust systemd's default five-start limit.
      unitConfig.StartLimitIntervalSec = 0;
      after = [
        "NetworkManager.service"
        "firewalld.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe refresh;
        RemainAfterExit = true;
      };
    };
    networking.networkmanager.dispatcherScripts = [
      {
        source = pkgs.writeShellScript "90-novpn" ''
          case "''${2:-}" in
            up|down|dhcp4-change|dhcp6-change|reapply|connectivity-change|vpn-up|vpn-down)
              ${lib.getExe refresh}
              ;;
          esac
        '';
      }
    ];
    systemd.user.slices.novpn = {
      description = "Applications routed outside VPN tunnels";
      unitConfig.ConditionUser = cfg.user;
    };
    systemd.user.services.novpn-anchor = {
      description = "Keep the novpn cgroup alive for socket matching";
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = cfg.user;
      serviceConfig = {
        Slice = "novpn.slice";
        ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
        Restart = "always";
      };
    };
    security.sudo.extraRules = [
      {
        users = [ cfg.user ];
        commands = [
          {
            command = "${config.systemd.package}/bin/systemctl restart novpn-firewall.service";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];
  };
}
