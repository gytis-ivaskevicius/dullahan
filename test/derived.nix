{
  pkgs,
  mkImage,
}:
# mkImage is the extension point a private deployment uses, so it gets a test.
pkgs.runCommand "dullahan-check-derived"
  {
    nativeBuildInputs = [
      pkgs.gnutar
      pkgs.gzip
      pkgs.jq
    ];
  }
  ''
    mkdir work
    cd work
    tar -xzf ${
      mkImage {
        name = "derived";
        users = [
          {
            name = "celty";
            uid = 1001;
            gid = 1000;
            home = "/home/celty";
          }
        ];
        home = "/home/celty";
        osRelease = {
          NAME = "celty";
          ID = "celty";
        };
        volumes = { "/home/celty" = { }; };
        extraCommands = ''
          echo marker > etc/celty-marker
          chmod 0644 etc/celty-marker
        '';
      }
    }
    layer=$(jq -r '.[0].Layers[0]' manifest.json)
    mkdir root
    tar --no-same-owner -p -xf "$layer" -C root

    fail() { echo "FAIL: $*" >&2; exit 1; }

    grep -qx 'celty:x:1001:1000::/home/celty:/bin/sh' root/etc/passwd || fail "user missing from passwd"
    grep -qx 'celty:x:1000:celty' root/etc/group || fail "user missing from group"
    grep -qx 'root:x:0:0:root:/root:/bin/sh' root/etc/passwd || fail "root entry lost"
    [ "$(cat root/etc/celty-marker)" = marker ] || fail "extraCommands did not run"
    [ "$(stat -c %a root/etc/celty-marker)" = 644 ] || fail "extraCommands modes not applied"
    grep -qx 'NAME="celty"' root/etc/os-release || fail "os-release NAME not overridable"
    grep -qx 'ID="celty"' root/etc/os-release || fail "os-release ID not overridable"
    test ! -e root/nix || fail "/nix leaked into derived image"

    echo "derived checks passed"
    touch $out
  ''
