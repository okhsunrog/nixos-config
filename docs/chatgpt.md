# ChatGPT desktop

`packages/chatgpt.nix` adapts the Nixpkgs `chatgpt` package to the official
Debian payload, pinned by version and SHA-256.

To update, change both in `packages/chatgpt.nix` and run
`framework-rebuild switch`. The build checks the installed version.

The app rewrites its bundled plugin manifests, so the launcher copies them to
`~/.cache/chatgpt/bundled-plugins-v2`. It uses native Wayland when
`WAYLAND_DISPLAY` is set; launch with `NIXOS_OZONE_WL=` to disable that.
