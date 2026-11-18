# TODO

- [ ] Physically test cancelling a saved hibernation session from the zbm-rs menu.
- [ ] Replace `NOPASSWD: ALL` for the user (`hosts/framework/default.nix`) with
  narrow rules, and move the scripts that `rebuild-framework.sh` runs as root
  out of the user-owned repository.
- [ ] Orbit ignores SIGTERM until systemd kills it; `orbit.service` stops after
  10 s as a workaround. Find out why its children do not exit.
- [ ] AyuGram PLEngine still uses WebKitGTK 2.54.1: it comes from its own flake
  input, so the system override does not reach it. Update it when convenient.
- [ ] Remove `nixpkgs-webkit` and `hosts/framework/webkit.nix` once the main
  nixpkgs has WebKitGTK 2.54.2 (WebKit bug #321993). Tangleaf has its own pin.
