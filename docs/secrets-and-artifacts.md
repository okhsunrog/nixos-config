# Secrets and private artifacts

| Location | Contents | Access |
| --- | --- | --- |
| [nixos-config](https://fgj.okhsunrog.dev/okhsunrog/nixos-config) | Nix modules, package recipes, version/hash pins, public trust certificates | Public |
| [nixos-secrets](https://fgj.okhsunrog.dev/okhsunrog/nixos-secrets) | SOPS ciphertext (`framework.enc.json`) | Private Git, the pinned `host-secrets` input |
| [private-artifacts](https://fgj.okhsunrog.dev/private-artifacts/-/packages) | NAC, Fleet/Orbit and VKey archives, the Pantum filter, Floppa's deployment file | Private Forgejo Packages |
| `/var/lib/sops-nix/key.txt` | The age key that decrypts the SOPS data | Laptop only, root, mode `000` |

`framework.enc.json` holds the password hashes, a read-only Forgejo token, the
Orbit enrollment environment and an encrypted backup of the signing keys. At
boot sops-nix decrypts the password hashes before user setup and the rest into
`/run/secrets`. `/root/.netrc` links to the token, so Nix and Git download
private inputs without tokens in URLs or derivations.

## Keys to back up

- **The age key.** It has a copy in the password manager. Losing both that copy
  and the laptop makes the SOPS data unrecoverable. Never put it in Git.
- **Signing keys** (Secure Boot PK/KEK/db, IMA, PCR, sbctl GUID): working copies
  in `/var/lib/secureboot` and `/var/lib/sbctl`, encrypted backup in
  `framework.enc.json`.
- **Mutable state not covered by home snapshots:** Orbit updater state, NAC
  registration and the TPM PKCS#11 database.

## Common tasks

Update a secret: edit and push `nixos-secrets`, then run
`nix flake update host-secrets` here and rebuild.

Update a private binary: publish a new package version in the registry, then
update `packages/artifacts.json`. Never replace an already pinned version.

Change Floppa's deployment file input: Nix fetches it with the evaluating
user's credentials, so lock it as root and copy the lock file back:

```sh
sudo nix flake update floppa-deployment --output-lock-file /var/lib/zbm-rs-public/framework-inputs.lock
cp /var/lib/zbm-rs-public/framework-inputs.lock flake.lock
```

`framework-rebuild` fetches a missing deployment file with root's netrc before
evaluating (`scripts/prefetch-framework-inputs.sh`).

## Recovery

Restore the age key to `ROOT/var/lib/sops-nix/key.txt` (root, mode `000`,
parent `0700`), then clone both repositories into `~/code`.

Build a mounted NixOS root from another system. `with-forgejo.sh` decrypts only
the Forgejo token into `/run` for this one command:

```sh
nix shell .#sops
sudo --preserve-env=PATH scripts/with-forgejo.sh /mnt/nixos \
  ../nixos-secrets/framework.enc.json \
  build .#nixosConfigurations.framework.config.system.build.toplevel \
  --out-link result-framework
```

Restore the signing keys. Existing different keys are never overwritten:

```sh
sudo --preserve-env=PATH scripts/restore-signing-keys.sh /mnt/nixos \
  ../nixos-secrets/framework.enc.json
```

The original Fleet DEB embeds `ORBIT_ENROLL_SECRET`, so the registry stores a
repacked archive without it; the secret comes from SOPS.
