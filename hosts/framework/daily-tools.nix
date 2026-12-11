{
  pkgs,
  lib,
  zen-browser,
  ...
}:
let
  flyline = import ../../packages/flyline.nix { inherit pkgs; };
in
{
  # Plasma enables the Orca screen reader by default; not part of this host set.
  services.orca.enable = false;
  environment.sessionVariables.LIBCLANG_PATH = "${pkgs.libclang.lib}/lib";
  networking.networkmanager.plugins = with pkgs; [
    networkmanager-openvpn
    networkmanager-openconnect
  ];

  # First migration slice: applications actually present on the Arch host.
  # Project-specific SDKs/libraries belong in project devShells.
  environment.systemPackages = with pkgs; [
    zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta
    # Keep the command name used by shell scripts; use the package's desktop ID.
    (pkgs.writeShellScriptBin "zen-browser" ''exec zen-beta "$@"'')
    # Daily desktop, documents and communication. Firefox is enabled by the corporate VKey module.
    google-chrome
    ayugram-desktop
    keepassxc
    nextcloud-client
    easyeffects
    libreoffice
    mpv
    kdePackages.ark
    kdePackages.gwenview
    kdePackages.okular
    kdePackages.spectacle
    kdePackages.kate
    kdePackages.kcalc
    kdePackages.filelight

    # Editors, version control and general development tools.
    vscode
    code-cursor
    zed-editor
    jetbrains-toolbox
    codex
    git-lfs
    git-filter-repo
    delta
    gh
    glab
    rustup
    gcc
    clang
    clang-tools
    lldb
    cmake
    ninja
    pkg-config
    gdb
    strace
    ccache
    just
    uv
    python3
    nodejs
    bun
    pnpm
    go
    shellcheck
    ruff

    # Terminal essentials and file transfer.
    ripgrep
    fd
    eza
    zoxide
    btop
    htop
    fastfetch
    flyline
    starship
    jq
    yq-go
    bc
    sqlite
    psmisc # fuser, pstree, killall
    dtc # device tree compiler/decompiler for the phone's DTBs
    tree
    rsync
    curl
    wget
    unzip
    zip
    p7zip
    file
    which
    man-pages
    wl-clipboard
    glib # gdbus for the existing Konsole theme watcher
    kdePackages.qttools # qdbus for existing desktop scripts

    # Android/USB/serial work and network diagnosis. VPN profiles are separate.
    android-tools # systemd's 70-uaccess.rules grants ADB/fastboot USB access.
    scrcpy
    dfu-util
    tio
    usbutils
    pciutils
    smartmontools
    nfs-utils
    openconnect
    openvpn
    wireguard-tools
    dnsutils
    nmap
    iperf3
    traceroute
    tcpdump
  ];

  programs.bash.interactiveShellInit = lib.mkAfter ''
    if [[ $TERM != linux && ''${FLYLINE:-1} != 0 ]]; then
      enable flyline 2>/dev/null || enable -f ${flyline}/lib/libflyline.so flyline
    fi
  '';

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };
  # Downloaded toolchains/editor helpers may expect a conventional ELF loader.
  programs.nix-ld.enable = true;
  # Native bindings in the migrated uv tools (D-Bus / desktop introspection).
  programs.nix-ld.libraries = with pkgs; [
    dbus
    glib
    libffi
    gobject-introspection
  ];
  programs.wireshark = {
    enable = true;
    package = pkgs.wireshark;
  };

  users.users.okhsunrog.extraGroups = [
    "dialout"
    "wireshark"
  ];

  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    nerd-fonts.jetbrains-mono
    nerd-fonts.lilex
  ];
}
