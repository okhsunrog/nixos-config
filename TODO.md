# TODO

- [ ] Move the scripts that `rebuild-framework.sh` runs as root out of the
  user-owned repository.
- [ ] Orbit ignores SIGTERM until systemd kills it; `orbit.service` stops after
  10 s as a workaround. Find out why its children do not exit.
