# Repository instructions

This is the personal NixOS configuration for a Framework Laptop 13 Intel Core
Ultra Series 1, installed as a new BE in an existing encrypted ZFS pool.

- Keep `nixpkgs` and `nixos-hardware` pinned with `nix flake lock`/`nix flake update`.
- Run `nix fmt`, ShellCheck on shell scripts, and the relevant flake checks.
- Boot integration changes require the disposable encrypted-pool VM test.
- Keep `/nix` within root so ZBM snapshots include their complete system closure.
- Preserve foreign BEs, pool features, `bootfs`, EFI files and firmware entries.
- Use tracked sessions for long builds/VMs; never launch an untracked shell job.
- Long compilations run on Mira (`docs/heavy-builds.md`). When `framework-rebuild`
  stops on a missing heavy package, start `framework-heavy build`; pass
  `--heavy-local` only when the owner asks for it.
- Never put password hashes or ZFS keys in Git or the Nix store, or print them.
- When reporting work, distinguish module/VM tests, actual ZBM firmware boot and
  physical hardware checks. This applies to reports, not to the docs.
- Use clear commits without generated-by, assistant or session attribution.
- Never publish review comments or replies; draft them in chat instead.
- Keep the working repositories in the owner's home, owned by the normal user.
  Git commits/pushes use that user's credentials; do not duplicate SSH keys into
  root's account. `/etc/nixos` links to the working configuration.
- `host-secrets` is a pinned private Git input containing SOPS ciphertext only.
  The age private key is root-owned mode 000 at `/var/lib/sops-nix/key.txt`, with
  an independent owner-managed password-manager backup. Never add it to Git.
- Private package downloads use the root-only runtime netrc. Never embed tokens
  or enrollment credentials into Nix expressions, URLs, derivations or archives.
- KDE and Niri share the primary home and both activate Home Manager. Keep
  ordinary application state shared and writable. Desktop exceptions must be
  explicit and prepared separately; rebuilds must not migrate personal files.

## Documentation

The reader is the owner running this laptop. Docs answer: what is this, how do
I use or update it, and why is something non-obvious set up this way.

- Explain why something is done a certain way in a short comment next to the
  code, with a link to the issue, PR or upstream docs where there is one. Write
  it as a note to yourself: enough to understand the reason and to find the full
  story, not the full story itself.
- Use docs only for procedures and for things that span several files.
- No journals: no migration logs, dated validation results, "tested on" notes,
  hashes, generation numbers or status snapshots. Commit messages hold those.
- Do not restate the code: versions, package lists and option values go stale.
- No defensive disclaimers such as "VM tests do not establish physical
  acceptance" unless a reader would otherwise do something wrong.
- Keep it short: plain sentences, and a command block when there is a procedure.
- Only document what was asked for or what a change makes necessary. Update or
  delete docs in the same change that makes them wrong.
