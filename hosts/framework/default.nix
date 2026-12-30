{ config, pkgs, ... }:
{
  imports = [
    ./hardware.nix
    ./storage.nix
    ./environments.nix
    ./home-manager.nix
    ./desktop.nix
    ./virtualisation.nix
    ./secureboot.nix
    ./efi.nix
    ./daily-tools.nix
    ./arctern.nix
    ./ayugram-plengine.nix
    ./peripherals.nix
    ./power.nix
    ./speaker-dsp
    ./secrets.nix
    ./floppa.nix
    ../../modules/novpn
    ../../modules/agent-root
  ];

  services.novpn = {
    enable = true;
    user = "okhsunrog";
    yandex.enable = true;
  };

  networking.hostName = "nova-nixos";
  networking.hostId = "00bab10c";
  networking.networkmanager.enable = true;
  # Keep the DNS and firewall backends used by Floppa and novpn.
  services.resolved.enable = true;
  networking.networkmanager.dns = "systemd-resolved";
  services.firewalld.enable = true;
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    backend = "firewalld";
    checkReversePath = "loose";
  };
  programs.firefox.enable = true;
  security.audit = {
    enable = true;
    backlogLimit = 8192;
  };
  security.auditd = {
    enable = true;
    settings = {
      max_log_file = 64;
      num_logs = 8;
      max_log_file_action = "ROTATE";
      log_group = "root";
    };
  };
  # Keep Arch's Wi-Fi profile bindings valid for this built-in adapter.
  systemd.network.links."10-framework-wifi" = {
    matchConfig.PermanentMACAddress = "8c:f8:c5:74:b2:56";
    linkConfig = {
      NamePolicy = "";
      Name = "wlan0";
    };
  };
  time.timeZone = "Europe/Moscow";
  i18n.defaultLocale = "en_US.UTF-8";
  # Plasma's migrated per-user format settings use British English.
  i18n.supportedLocales = [
    "en_US.UTF-8/UTF-8"
    "en_GB.UTF-8/UTF-8"
    "ru_RU.UTF-8/UTF-8"
  ];
  # sudo needs a fingerprint or the password, except inside a window opened
  # with `sudo agent-root on` before handing maintenance to an agent.
  security.agentRoot = {
    enable = true;
    user = "okhsunrog";
    snapshotDataset = config.framework.storage.rootDataset;
  };
  console.keyMap = "ru";

  programs.bash.interactiveShellInit = ''
    if (( EUID == 0 )); then
      HISTSIZE=100000
      HISTFILESIZE=200000
      shopt -s histappend
    fi
  '';
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };
  users.users.okhsunrog = {
    isNormalUser = true;
    uid = 1000;
    group = "okhsunrog";
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
    ];
  };
  users.groups.okhsunrog.gid = 1000;
  zramSwap.enable = true;
  zramSwap.memoryPercent = 25;
  environment.systemPackages = with pkgs; [
    git
    nssTools
    tpm2-tools
  ];
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  # Long local builds (AyuGram, Rust packages) otherwise make the desktop unusable:
  # idle priority yields the CPU and disk, and fewer parallel compilers leave
  # memory for the session (all 18 threads of a C++ build exhaust 30 GB).
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";
  nix.settings = {
    cores = 8;
    max-jobs = 2;
  };
  # Mira builds the long compilations and signs them; see docs/heavy-builds.md.
  nix.settings.trusted-public-keys = [ "mira-heavy-1:8vWt7Dye2c6oI2KSR85T9SmdtNHj+c7IeOgfKysQRZY=" ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
  system.stateVersion = "26.05";
}
