{ config, lib, ... }: {
  imports = [ ../../modules/corporate ];
  sops.secrets.orbit-environment.mode = "0600";
  services.corporate-workstation = {
    enable = true;
    user = "okhsunrog";
    orbitEnvironmentFile = config.sops.secrets.orbit-environment.path;
  };
  systemd.services.orbit = {
    requires = [ "sops-install-secrets.service" ];
    after = [ "sops-install-secrets.service" ];
    # Bound shutdown while Orbit's graceful termination is investigated.
    serviceConfig.TimeoutStopSec = lib.mkForce 10;
  };
}
