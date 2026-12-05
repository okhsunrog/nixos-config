# Nixpkgs' systemd plus a fix for suspend-then-hibernate never hibernating when
# the RTC wakes a little before systemd's deadline (systemd/systemd#38193).
{ pkgs }:
pkgs.systemd.overrideAttrs (previous: {
  patches = previous.patches ++ [ ./systemd-s2h-timer.patch ];
  # Exercise real timerfds, including the early-wake skews measured on the
  # Framework. The full upstream suite does not run in this build sandbox.
  postBuild = (previous.postBuild or "") + ''
    ninja test-sleep-timer
    ./test-sleep-timer
  '';
})
