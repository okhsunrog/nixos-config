{
  config,
  lib,
  pkgs,
  dux-shell,
  dux-calendar,
  dux-files,
  dux-search,
  dux-gop,
  ...
}:
let
  templates = "${dux-shell}/core/internal/config/embedded";
  baseConfig =
    builtins.replaceStrings
      [
        "// layout \"us,ru\""
        "// options \"grp:win_space_toggle,compose:ralt,ctrl:nocaps\""
        "environment {"
      ]
      [
        "layout \"us,ru\""
        "options \"grp:caps_toggle\""
        ''
          environment {
            QT_QPA_PLATFORMTHEME "qtengine"
            QT_QPA_PLATFORMTHEME_QT6 "qtengine"
            XCURSOR_THEME "Bibata-Modern-Ice"
            XCURSOR_SIZE "24"
        ''
      ]
      (builtins.readFile "${templates}/niri.kdl")
    + ''

      // Refresh variables for compositor launches without restarting the session.
      include optional=true "/run/user/1000/session-environment/niri.kdl"

      // The transparent ChatGPT voice window exposes its full focus ring.
      window-rule {
          match app-id="^chatgpt$" is-floating=true
          focus-ring { off; }
      }

      // Keep the media viewer above the chat instead of in the scrolling layout.
      window-rule {
          match app-id=r#"^com\.ayugram\.desktop$"# title="^Media viewer$"
          open-floating true
          open-fullscreen false
          open-maximized false
          open-maximized-to-edges false
          default-column-width { proportion 1.0; }
          default-window-height { proportion 1.0; }
          border { off; }
          focus-ring { off; }
          geometry-corner-radius 0
      }

      // Keep dictation previews compact and separate from the scrolling layout.
      window-rule {
          match app-id=r#"^ru\.okhsunrog\.dictate-qt$"#
          match app-id=r#"^ru\.okhsunrog\.dictate$"#
          open-floating true
          open-maximized false
          open-maximized-to-edges false
          open-fullscreen false
          default-column-width { fixed 640; }
          default-window-height { fixed 480; }
      }
    '';
  defaults = lib.genAttrs [ "colors" "layout" "alttab" "binds" "input" ] (
    name:
    pkgs.writeText "niri-dms-${name}.kdl" (
      builtins.replaceStrings [ "{{TERMINAL_COMMAND}}" ] [ "rio" ] (
        builtins.readFile "${templates}/niri-${name}.kdl"
      )
    )
  );
in
{
  imports = [
    dux-shell.homeModules.default
    dux-calendar.homeModules.default
    dux-files.homeModules.default
    dux-search.homeModules.default
  ];
  home.packages = [
    dux-gop.packages.${pkgs.stdenv.hostPlatform.system}.default
    pkgs.adw-gtk3
    pkgs.bibata-cursors
  ];
  programs.dank-material-shell = {
    enable = true;
    package = import ../../../packages/dux-shell.nix { inherit pkgs dux-shell; };
    systemd.enable = true;
    enableSystemMonitoring = true;
    enableVPN = true;
    enableDynamicTheming = true;
    enableAudioWavelength = true;
    # Events are supplied by Dux Calendar; omit the legacy khal backend.
    enableCalendarEvents = false;
    # GUI settings and session state remain writable in the shared home.
  };
  systemd.user.services.dms.Service.Environment = [
    "QT_QPA_PLATFORMTHEME=qtengine"
    "QT_QPA_PLATFORMTHEME_QT6=qtengine"
    "DMS_GTK_DATA_HOME=${config.home.homeDirectory}/.local/share/niri"
    "DMS_GTK_THEME_PREFIX=Dux-"
    "DMS_MANAGE_GTK=1"
    # Open shell menus above other overlays, including interview hints.
    "DMS_POPOUT_LAYER=overlay"
  ];
  home.activation.duxSessionEnvironment = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.escapeShellArg "${config.home.homeDirectory}/.local/bin/session-environment"} configure-dms \
      ${lib.escapeShellArg "${config.home.homeDirectory}/.local/bin/session-environment"}
  '';
  # Seed a writable plugin configuration. Dux subsequently owns colorScheme
  # and iconTheme; other choices remain editable and survive rebuilds.
  home.activation.duxQtDefaults = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ ! -e "$HOME/.config/qtengine/config.json" ]; then
      run ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/qtengine"
      run ${pkgs.coreutils}/bin/install -m 0644 ${
        pkgs.writeText "niri-qtengine.json" (
          builtins.toJSON {
            theme = {
              style = "breeze";
              colorScheme = "${config.home.homeDirectory}/.local/share/color-schemes/DankMatugen.colors";
            };
          }
        )
      } "$HOME/.config/qtengine/config.json"
    fi
  '';
  programs.dank-calendar = {
    enable = true;
    systemd.enable = true;
  };
  programs.dux-files = {
    enable = true;
    systemd.enable = true;
  };
  programs.dsearch.enable = true;
  systemd.user.services.dsearch = {
    Unit.PartOf = [ "graphical-session.target" ];
    Install.WantedBy = lib.mkForce [ "graphical-session.target" ];
  };
  xdg.enable = true;
  # Keep the settings file writable while pinning the authentication policy.
  # Other preferences remain editable through the Dux UI.
  home.activation.duxLockAuth = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${
      lib.getExe (
        pkgs.writeShellApplication {
          name = "configure-dux-lock-auth";
          runtimeInputs = [
            pkgs.jq
            pkgs.coreutils
          ];
          text = ''
            settings_file=$1
            mkdir -p "$(dirname "$settings_file")"
            source_file=$settings_file
            if [[ ! -e "$source_file" ]]; then
              source_file=/dev/null
            fi
            staged_file=$(mktemp "$settings_file.XXXXXX")
            trap 'rm -f "$staged_file"' EXIT
            jq -s 'if length == 0 then {} else .[0] end | . + {
              enableFprint: true,
              greeterEnableFprint: false,
              enableU2f: false,
              greeterEnableU2f: false,
              lockPamPath: "/etc/pam.d/dankshell",
              lockPamInlineFprint: false,
              lockPamExternallyManaged: false
            }' "$source_file" > "$staged_file"
            if ! cmp -s "$staged_file" "$settings_file"; then
              mv "$staged_file" "$settings_file"
            fi
          '';
        }
      )
    } ${lib.escapeShellArg "${config.xdg.configHome}/dms/settings.json"}
  '';
  xdg.configFile."niri-mimeapps.list".text = ''
    [Default Applications]
    inode/directory=dev.duxlabs.files.desktop;
  '';
  xdg.configFile."xdg-terminals.list".text = "rio.desktop\n";
  xdg.configFile."niri/config.kdl".text = baseConfig;
  # These Plasma integration modules can survive in a migrated GTK profile.
  # Only clean the active Niri profile; preserve other user-selected modules.
  home.activation.niriGtkModules = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${pkgs.uv}/bin/uv run --offline --no-project --no-cache --no-managed-python \
      --python ${pkgs.python3}/bin/python3 ${./clean-niri-gtk.py}
  '';
  # DMS edits its own generated includes. Seed them once, without making them
  # immutable or replacing user changes on subsequent rebuilds.
  home.activation.duxNiriDefaults = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${lib.concatMapStringsSep "\n" (name: ''
      if [ ! -e "$HOME/.config/niri/dms/${name}.kdl" ]; then
        run ${pkgs.coreutils}/bin/install -D -m 0644 ${defaults.${name}} "$HOME/.config/niri/dms/${name}.kdl"
      fi
    '') (lib.attrNames defaults)}
  '';
}
