{
  pkgs,
  lib,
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

  # Shared tools and desktop components. Personal applications live in apps/.
  # Project-specific SDKs/libraries belong in project devShells.
  environment.systemPackages = with pkgs; [
    (pkgs.writeShellScriptBin "framework-apps" ''exec /etc/nixos/scripts/framework-apps.sh "$@"'')
    kdePackages.ark
    kdePackages.gwenview
    kdePackages.okular
    kdePackages.spectacle
    kdePackages.kate
    kdePackages.kcalc
    kdePackages.filelight

    # Editors, version control and general development tools.
    git-lfs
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
    poppler-utils # pdftotext, pdftoppm: locate pages in large PDFs before OCR
    file
    which
    man-pages
    wl-clipboard
    glib # gdbus for the existing Konsole theme watcher
    kdePackages.qttools # qdbus for existing desktop scripts

    # Android/USB/serial work and network diagnosis. VPN profiles are separate.
    android-tools # systemd's 70-uaccess.rules grants ADB/fastboot USB access.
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
