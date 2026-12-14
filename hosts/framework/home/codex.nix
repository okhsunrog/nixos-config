{ pkgs, ... }:
{
  # The Bun release bundles ALSA and looks up its config and plugins under /usr.
  # Keep the PipeWire default but hide NixOS's newer pcm_type.libs syntax.
  home.file.".local/bin/codex".source = pkgs.writeShellScript "codex-with-pipewire" ''
    set -eu
    cli="$HOME/.bun/bin/codex"
    if [[ ! -x "$cli" ]]; then
      echo "Missing $cli. Install @openai/codex with Bun." >&2
      exit 127
    fi

    # Nested invocations inherit the audio mounts.
    if [[ /usr/share/alsa -ef ${pkgs.alsa-lib}/share/alsa && /usr/lib/alsa-lib -ef /run/current-system/sw/lib/alsa-lib ]]; then
      exec "$cli" "$@"
    fi
    mounts=()
    modules=/etc/alsa/conf.d/49-pipewire-modules.conf
    if [[ -f "$modules" ]]; then
      mounts+=(--ro-bind ${pkgs.writeText "empty-alsa-module-config" ""} "$(${pkgs.coreutils}/bin/realpath "$modules")")
    fi
    exec ${pkgs.bubblewrap}/bin/bwrap \
      --bind / / --dev-bind /dev /dev --tmpfs /usr --ro-bind /usr/bin /usr/bin \
      --dir /usr/share --dir /usr/lib \
      --ro-bind ${pkgs.alsa-lib}/share/alsa /usr/share/alsa \
      --ro-bind /run/current-system/sw/lib/alsa-lib /usr/lib/alsa-lib \
      "''${mounts[@]}" -- "$cli" "$@"
  '';
}
