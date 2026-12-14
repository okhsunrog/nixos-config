{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "novpn-routing";
  nodes = {
    client = { ... }: {
      imports = [ ../modules/novpn ];
      virtualisation.vlans = [
        1
        2
      ];
      networking.useDHCP = false;
      networking.networkmanager = {
        enable = true;
        dns = "systemd-resolved";
        settings.main.no-auto-default = "*";
      };
      services.resolved.enable = true;
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "192.168.1.1";
          prefixLength = 24;
        }
      ];
      networking.interfaces.eth1.ipv6.addresses = [
        {
          address = "2001:db8:1::1";
          prefixLength = 64;
        }
      ];
      networking.interfaces.eth2.ipv4.addresses = [
        {
          address = "192.168.2.1";
          prefixLength = 24;
        }
      ];
      networking.defaultGateway = "192.168.1.2";
      networking.defaultGateway6 = {
        address = "2001:db8:1::2";
        interface = "eth1";
      };
      networking.firewall = {
        enable = true;
        backend = "firewalld";
        checkReversePath = "loose";
      };
      services.firewalld.enable = true;
      networking.nftables.enable = true;
      services.novpn = {
        enable = true;
        user = "tester";
      };
      users.users.tester = {
        isNormalUser = true;
        uid = 1000;
        linger = true;
      };
      environment.systemPackages = [
        pkgs.curl
        pkgs.jq
        pkgs.nftables
        pkgs.python3
      ];
    };
    uplink = { ... }: {
      virtualisation.vlans = [
        1
        2
      ];
      networking.useDHCP = false;
      networking.firewall.enable = false;
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "192.168.1.2";
          prefixLength = 24;
        }
      ];
      networking.interfaces.eth1.ipv6.addresses = [
        {
          address = "2001:db8:1::2";
          prefixLength = 64;
        }
      ];
      networking.interfaces.eth2.ipv4.addresses = [
        {
          address = "192.168.2.2";
          prefixLength = 24;
        }
      ];
      networking.interfaces.lo.ipv4.addresses = [
        {
          address = "198.18.0.1";
          prefixLength = 32;
        }
      ];
      networking.interfaces.lo.ipv6.addresses = [
        {
          address = "2001:db8:99::1";
          prefixLength = 128;
        }
      ];
      systemd.services.http = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python -m http.server 8080 --bind ::";
      };
      services.dnsmasq = {
        enable = true;
        settings = {
          no-resolv = true;
          address = [ "/direct.test/198.18.0.1" ];
          log-queries = true;
        };
      };
    };
  };
  testScript = ''
    start_all()
    uplink.wait_for_unit("http.service")
    uplink.wait_until_succeeds("ip -4 addr show dev lo | grep -F 198.18.0.1/32")
    uplink.wait_until_succeeds("ip -6 addr show dev lo | grep -F 2001:db8:99::1/128")
    client.wait_for_unit("multi-user.target")
    client.wait_for_unit("user@1000.service")
    client.wait_for_unit("NetworkManager.service")
    uplink.wait_for_unit("dnsmasq.service")
    # DNS belongs to the actual physical links, independent of resolved's VPN DNS.
    for interface, subnet in [("eth1", 1), ("eth2", 2)]:
        client.succeed(f"nmcli con add type ethernet con-name direct-{interface} ifname {interface} ipv4.method manual ipv4.addresses 192.168.{subnet}.1/24 ipv4.dns 192.168.{subnet}.2 ipv4.never-default yes ipv6.method ignore; nmcli con up direct-{interface}")
    client.succeed("ip route replace default via 192.168.1.2 dev eth1; ip -6 addr replace 2001:db8:1::1/64 dev eth1; ip -6 route replace default via 2001:db8:1::2 dev eth1")
    user = "runuser -u tester -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
    systemctl = client.succeed("readlink -f /run/current-system/systemd/bin/systemctl").strip()
    client.succeed(user + "systemctl --user start novpn-anchor")
    client.succeed(user + f"sudo -n {systemctl} restart novpn-firewall.service")
    # A carrier-up dummy models Floppa's full tunnel and stays eligible for resolved.
    client.succeed("ip link add vpn-test type dummy; ip addr add 10.66.66.1/24 dev vpn-test; ip link set vpn-test up; ip route add default dev vpn-test table 1718382448; ip rule add priority 31000 not fwmark 0x666c6f70 lookup main suppress_prefixlength 0; ip rule add priority 31010 not fwmark 0x666c6f70 lookup 1718382448")
    client.succeed("ip -6 addr add fd66::1/64 dev vpn-test; ip -6 route add default dev vpn-test table 1718382448; ip -6 rule add priority 31000 not fwmark 0x666c6f70 lookup main suppress_prefixlength 0; ip -6 rule add priority 31010 not fwmark 0x666c6f70 lookup 1718382448")
    client.succeed("resolvectl dns vpn-test 10.66.66.53; resolvectl domain vpn-test '~.'")
    client.fail("timeout 5 getent ahostsv4 direct.test")
    client.fail("curl --noproxy '*' --max-time 3 -fsS http://198.18.0.1:8080")
    def direct(url):
        return user + "systemd-run --user --wait --pipe --collect --slice=novpn.slice curl --noproxy '*' --max-time 5 -fsS " + url
    try:
        client.succeed(direct("http://198.18.0.1:8080"))
    except Exception:
        print(client.succeed("ip -4 rule; ip -4 route show table 51821; ip -4 route get 198.18.0.1 mark 0xca6c; nft list ruleset; sysctl net.ipv4.conf.all.rp_filter net.ipv4.conf.eth1.rp_filter"))
        print(uplink.succeed("ip addr; ip route; journalctl -u http --no-pager"))
        raise
    client.succeed(direct("http://[2001:db8:99::1]:8080"))
    def direct_dns(url):
        return user + "systemd-run --user --wait --pipe --collect --slice=novpn.slice novpn-direct-dns curl --noproxy '*' --max-time 5 -fsS " + url
    client.succeed(direct_dns("http://direct.test:8080"))
    # Chromium must not be able to move its main process to a different slice.
    session = user + "systemd-run --user --wait --pipe --collect --slice=novpn.slice novpn-browser-session "
    client.fail(session + "busctl --user call org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager GetUnit s default.target")
    client.succeed(session + "novpn-direct-dns curl --noproxy '*' --max-time 5 -fsS http://direct.test:8080")
    client.succeed("grep 'nameserver 192.168.1.2' /run/novpn/resolv.conf")
    client.succeed(user + "systemd-run --user --expand-environment=no --unit=dns-view --slice=novpn.slice novpn-direct-dns sh -c 'echo $$ > /run/user/1000/dns-view.pid; exec sleep infinity'")
    client.wait_for_unit("dns-view.service", "tester")
    client.wait_until_succeeds("test -s /run/user/1000/dns-view.pid")
    dns_pid = client.succeed("cat /run/user/1000/dns-view.pid").strip()
    client.succeed("nft list table inet novpn | grep -E 'counter packets [1-9]'")
    # A corporate split default in main must never become a direct default.
    client.succeed("ip tuntap add dev corp-test mode tun; ip link set corp-test up; ip route add 0.0.0.0/1 dev corp-test; ip route add 128.0.0.0/1 dev corp-test")
    client.succeed("systemctl restart novpn-firewall")
    client.succeed(direct("http://198.18.0.1:8080"))
    client.succeed(direct_dns("http://direct.test:8080"))
    # Switch the physical default, as after Ethernet/Wi-Fi/USB network changes.
    client.succeed("ip route replace default via 192.168.2.2 dev eth2; systemctl restart novpn-firewall")
    client.succeed("ip route get 198.18.0.1 mark 0xca6c | grep eth2")
    client.succeed(direct("http://198.18.0.1:8080"))
    client.succeed(direct_dns("http://direct.test:8080"))
    # An already running application must see the new DNS file after replacement.
    client.succeed(f"grep 'nameserver 192.168.2.2' /proc/{dns_pid}/root/etc/resolv.conf")
    # No DNS on a still-working uplink must not fall back to resolved/nscd.
    client.succeed('nmcli con mod direct-eth2 ipv4.dns ""; nmcli device reapply eth2; ip route replace default via 192.168.2.2 dev eth2; systemctl restart novpn-firewall')
    client.succeed(direct("http://198.18.0.1:8080"))
    client.fail(direct_dns("http://direct.test:8080"))
    client.succeed("nmcli con mod direct-eth2 ipv4.dns 192.168.2.2; nmcli device reapply eth2; ip route replace default via 192.168.2.2 dev eth2; systemctl restart novpn-firewall")
    # No physical default: do not fall back into either VPN.
    client.succeed("ip route del default; systemctl restart novpn-firewall")
    client.fail(direct("http://198.18.0.1:8080"))
    client.fail("ip route get 198.18.0.1 mark 0xca6c")
    client.fail(direct_dns("http://direct.test:8080"))
    client.succeed("grep 'nameserver 192.0.2.53' /run/novpn/resolv.conf")
    client.fail("ip route get 192.0.2.53 mark 0xca6c")
    # Re-resolve the cgroup after a user unit is recreated.
    client.succeed("ip route add default via 192.168.1.2 dev eth1")
    client.succeed(user + "systemctl --user stop dns-view novpn-anchor novpn.slice")
    client.succeed(user + "systemctl --user start novpn-anchor")
    client.succeed(user + f"sudo -n {systemctl} restart novpn-firewall.service")
    client.succeed(direct("http://198.18.0.1:8080"))
  '';
}
