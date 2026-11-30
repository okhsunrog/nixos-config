{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "framework-agent-root";
  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ ../modules/agent-root ];
      security.agentRoot = {
        enable = true;
        user = "tester";
        snapshotDataset = "tank/root";
        keepSnapshots = 2;
      };
      users.users.tester = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
      };
      # A narrow rule, like the host's VPN helpers: it must work outside the window.
      security.sudo.extraRules = [
        {
          users = [ "tester" ];
          commands = [
            {
              command = "${pkgs.coreutils}/bin/true";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
      boot.supportedFilesystems = [ "zfs" ];
      networking.hostId = "8425e349";
      virtualisation.emptyDiskImages = [ 512 ];
    };
  testScript = ''
    import shlex

    grant = "/run/sudoers.d/agent-root"
    root_command = "su - tester -c " + shlex.quote("sudo -n id -u")

    def tester(command):
        return "su - tester -c " + shlex.quote(command)

    def snapshots():
        return machine.succeed("zfs list -H -t snapshot -o name -s creation tank/root").split()

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed("zpool create -f tank /dev/vdb", "zfs create tank/root", "zfs snapshot tank/root@manual")

    with subtest("closed by default; narrow rules keep working"):
        machine.fail(root_command)
        machine.succeed(tester("sudo -n ${pkgs.coreutils}/bin/true"))
        assert machine.succeed(tester("agent-root status")).strip() == "closed"
        machine.fail(tester("agent-root on"))
        machine.fail(root_command)

    with subtest("an open window gives passwordless root and a rollback point"):
        machine.succeed("agent-root on 1h")
        assert machine.succeed(root_command).strip() == "0"
        assert machine.succeed(tester("agent-root status")).startswith("open until ")
        assert machine.succeed(f"stat -c '%a %U' {grant}").split() == ["440", "root"]
        machine.succeed("systemctl is-active agent-root-expire.timer", "visudo -c")
        assert len(snapshots()) == 2

    with subtest("the user can close it"):
        machine.succeed(tester("sudo -n agent-root off"))
        machine.fail(root_command, f"test -e {grant}", "systemctl is-active agent-root-expire.timer")

    with subtest("the deadline holds without the cleanup timer"):
        machine.succeed("agent-root on 5s", "systemctl stop agent-root-expire.timer")
        machine.succeed(root_command)
        machine.wait_until_fails(root_command, timeout=60)
        machine.succeed(f"test -e {grant}")
        assert machine.succeed("agent-root status").strip() == "closed"
        machine.succeed("agent-root off")

    with subtest("the timer removes an expired grant"):
        machine.succeed("agent-root on 5s")
        machine.wait_until_fails(f"test -e {grant}", timeout=60)
        machine.fail(root_command)

    with subtest("only its own old snapshots are pruned"):
        for _ in range(3):
            machine.succeed("sleep 1.1", "agent-root on 1h")
        names = snapshots()
        assert names[0] == "tank/root@manual", names
        assert len(names) == 3 and all("@agent-root-" in name for name in names[1:]), names
        machine.succeed("agent-root off")

    with subtest("invalid durations leave it closed"):
        for duration in ("banana", "0h", "25h", "2 h"):
            machine.fail(f"agent-root on {shlex.quote(duration)}")
        machine.fail(root_command, f"test -e {grant}")
  '';
}
