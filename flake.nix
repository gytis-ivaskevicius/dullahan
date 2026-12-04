{
  description = "dullahan: a stateful Nix runtime for containers";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = nixpkgs.lib;
      static = pkgs.pkgsStatic;

      mkImage =
        {
          name ? "dullahan",
          tag ? "latest",
          # The deployment owns the identity: PATH, WorkingDir and the volume
          # all follow this, so nothing about the user is baked in.
          home ? "/home/nixbase",
          # Appended to the base passwd/group.  A derived image needs its own
          # account only if it drops privileges to a name.
          users ? [ ],
          # /etc/os-release.  Defaults follow `name`; a derived image overrides
          # what it wants (ID, PRETTY_NAME, ...).
          osRelease ? { },
          # Runs in the writable layer: add files, then chmod what must not be
          # read-only.  Directory `bin/`, `etc/` etc. already exist.
          extraCommands ? "",
          cmd ? [ "/bin/bootstrap/dullahan-start" ],
          env ? [ ],
          volumes ? { },
        }:
        let
          release = {
            NAME = name;
            ID = name;
            PRETTY_NAME = "${name} (Nix runtime for containers)";
            VERSION_ID = "1";
          } // osRelease;
        in
        pkgs.dockerTools.buildLayeredImage {
          inherit name tag;
          # Both are needed to keep /nix/store out of the image: the volume
          # owns it outright, the image carries no store paths at all.
          contents = [ ];
          includeStorePaths = false;
          maxLayers = 2;

          extraCommands = ''
            set -eu
            mkdir -p bin/bootstrap etc/nix etc/ssl/certs tmp usr/bin

            cp -L ${static.nix}/bin/nix bin/nix
            for c in nix-build nix-env nix-store; do
              ln -s nix "bin/$c"
            done

            # Busybox lives off PATH: only PID 1 and nix itself get it, so a
            # shell in this image does not pretend to have coreutils.
            cp -L ${static.busybox}/bin/busybox bin/bootstrap/busybox
            for a in $(bin/bootstrap/busybox --list); do
              ln -s busybox "bin/bootstrap/$a"
            done
            ln -s bootstrap/busybox bin/sh

            # /bin/sh stays busybox ash.  Anything that needs bash uses
            # `#!/usr/bin/env bash`, so provide the POSIX lookup path; bash
            # itself comes from the deployment's profile.
            ln -s /bin/bootstrap/env usr/bin/env

            # 0666: substituters and trusted keys should be addable at runtime.
            install -m 0666 ${./nix.conf} etc/nix/nix.conf
            install -m 0644 ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt \
              etc/ssl/certs/ca-certificates.crt
            install -m 0755 ${./init/boot} bin/bootstrap/dullahan-boot
            install -m 0755 ${./init/start} bin/bootstrap/dullahan-start

            printf '%s\n' ${
              lib.escapeShellArgs (lib.mapAttrsToList (k: v: "${k}=\"${v}\"") release)
            } > etc/os-release

            printf 'root:x:0:0:root:/root:/bin/sh\n' > etc/passwd
            printf 'root:x:0:\n' > etc/group
            ${builtins.concatStringsSep "\n" (
              map (
                u: ''
                  printf '${u.name}:x:${toString u.uid}:${toString u.gid}::${u.home}:/bin/sh\n' >> etc/passwd
                  grep -q "^[^:]*:[^:]*:${toString u.gid}:" etc/group ||
                    printf '${u.group or u.name}:x:${toString u.gid}:${u.name}\n' >> etc/group
                ''
              ) users
            )}

            chmod 1777 tmp
            ${extraCommands}
          '';

          config = {
            Env = [
              "PATH=${home}/.nix-profile/bin:/bin"
              "HOME=${home}"
            ]
            ++ env;
            Entrypoint = [ "/bin/bootstrap/dullahan-boot" ];
            Cmd = cmd;
            WorkingDir = home;
            StopSignal = "SIGTERM";
            Volumes = {
              "/nix" = { };
              ${home} = { };
            } // volumes;
          };
        };
    in
    {
      lib = { inherit mkImage; };

      packages.${system} = {
        default = self.lib.mkImage { };
      };

      checks.${system} = {
        boot = import ./test/boot.nix {
          inherit pkgs;
          image = self.packages.${system}.default;
        };
        derived = import ./test/derived.nix {
          inherit pkgs;
          inherit (self.lib) mkImage;
        };
      };
    };
}
