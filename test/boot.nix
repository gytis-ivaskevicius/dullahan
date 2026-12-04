{
  pkgs,
  image,
}:
# Unpacks the real image artefact, then boots it under proot against empty
# volumes.  proot is what makes this testable without a container runtime.
pkgs.runCommand "dullahan-check-boot"
  {
    nativeBuildInputs = [
      pkgs.proot
      pkgs.gnutar
      pkgs.gzip
      pkgs.jq
      pkgs.file
    ];
  }
  ''
    mkdir work
    cd work
    tar -xzf ${image}
    layer=$(jq -r '.[0].Layers[0]' manifest.json)
    mkdir root
    tar --no-same-owner -p -xf "$layer" -C root

    fail() { echo "FAIL: $*" >&2; exit 1; }

    # The volume owns /nix; the image must not ship any part of it.
    test ! -e root/nix || fail "/nix present in image"
    test -L root/usr/bin/env || fail "no /usr/bin/env"
    [ "$(ls -A root/usr)" = bin ] && [ "$(ls -A root/usr/bin)" = env ] \
      || fail "/usr contains more than bin/env"
    test -f root/bin/nix || fail "no /bin/nix"
    file root/bin/nix | grep -q 'statically linked' || fail "/bin/nix is dynamic"
    [ "$(stat -c %a root/tmp)" = 1777 ] || fail "/tmp is not 1777"
    [ "$(stat -c %a root/etc/nix/nix.conf)" = 666 ] || fail "nix.conf is not writable"
    grep -q '^root:' root/etc/passwd || fail "no root in /etc/passwd"
    test -x root/bin/dullahan-start || fail "start missing"
    # Every busybox applet, not a hand-picked subset, and off PATH.
    test -x root/bin/bootstrap/sed || fail "busybox applets are not all linked"
    test -x root/bin/bootstrap/awk || fail "busybox applets are not all linked"
    test ! -e root/bin/ls || fail "busybox applets leaked onto PATH"
    test -x root/bin/sh || fail "no /bin/sh"
    grep -q '^ID=dullahan$' root/etc/os-release || fail "no os-release"

    mkdir -p vol home

    boot() {
      HOME=/home/nixbase proot -r "$PWD/root" -b "$PWD/vol:/nix" \
        -b "$PWD/home:/home/nixbase" -b /proc -b /dev -w / \
        /usr/bin/env "PATH=''${PAYLOAD_PATH:-$PATH}" /bin/dullahan-boot "$@"
    }

    # Fresh volume: boot creates the layout and nix runs from it.
    boot /bin/nix --offline --version > out
    grep -q 'nix (Nix)' out || fail "nix does not run on an empty volume"
    test -d vol/store || fail "boot did not create /nix/store"
    test -d vol/var/nix/profiles || fail "boot did not create profiles"

    boot /bin/nix eval --offline --raw --expr '"eval-ok"' > out
    grep -qx 'eval-ok' out || fail "nix eval failed"
    boot /bin/nix build --offline --no-link --print-out-paths --impure \
      --expr 'derivation { name = "t"; system = "x86_64-linux"; builder = "/bin/sh"; args = [ "-c" "echo built > $out" ]; }' > out
    grep -q '/nix/store/' out || fail "nix build failed"

    # No upper layer: explain and exit non-zero.
    if boot /bin/dullahan-start < /dev/null > out 2>&1; then
      fail "start succeeded without a flake"
    fi
    grep -q 'activationPackage' out || fail "start does not explain the next step"

    # Boot hands over the deployment PATH, not its bootstrap one.
    PAYLOAD_PATH=/usr/bin:/bin boot /bin/sh -c \
      'case ":$PATH:" in *:/bin/bootstrap:*) exit 1;; esac; printf "%s" "$PATH"' > out
    grep -qx '/usr/bin:/bin' out || fail "boot leaked the bootstrap PATH"

    echo "boot checks passed"
    touch $out
  ''
