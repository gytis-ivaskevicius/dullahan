# dullahan

A stateful Nix runtime for containers: a static `nix`, a busybox userland, and
two volumes. The image carries no store paths, so `/nix` is entirely yours.

```
nix build .#default && docker load < result
docker run -v nix:/nix -v home:/home/nixbase dullahan:latest
```

## Contract

`/bin/dullahan-boot` is PID 1: it creates `/nix/{store,var/nix/{profiles,gcroots}}`
and `$HOME`, then execs `/bin/dullahan-start`. With `UID=uid[:gid]` it
chowns the volumes once and drops privileges.

`dullahan-start` builds `<flake>#homeConfigurations.<user>.activationPackage`
and runs it when there is no generation yet, then execs
`~/.nix-profile/bin/dullahan-init`. The flake comes from `FLAKE`, set by the
deployment; the base does not guess a path. The user is `basename $HOME`.
With no generation and no `FLAKE`, it reports what is missing and exits
non-zero.  Boot restores the deployment's `PATH` before handing over, so the
busybox applets are not visible afterwards.

Image config: `/bin/nix`, `/bin/sh` (busybox ash), `/bin/bootstrap/` (off
PATH), `/usr/bin/env` (for `#!/usr/bin/env bash`; bash comes from the
profile), `/etc/nix/nix.conf` (0666), CA bundle, `/etc/os-release`,
`/etc/{passwd,group}`.

## Derived images

```nix
dullahan.lib.mkImage {
  name = "celty";
  home = "/home/celty";
  users = [ { name = "celty"; uid = 1000; gid = 1000; home = "/home/celty"; } ];
  env = [ "FLAKE=/etc/dullahan/flake" ];
  extraCommands = "mkdir -p etc/dullahan/flake && cp -a ${flake}/. etc/dullahan/flake/";
}
```

`extraCommands` runs in the writable layer, which is the only place file modes
and extra files can be set.

## Notes

`nix` is static and 43 MB; it is nearly the whole image. Do not put a container
runtime in here — it belongs in a derived image.
