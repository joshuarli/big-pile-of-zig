#!/usr/bin/env bash
set -euo pipefail
test "$(id -u)" -ne 0
test "$(uname -s):$(uname -m)" = Linux:x86_64
out=/proof/evidence
old=tests/xsh-contract/rootfs/metadata-sparse-copy
new=tests/xsh-contract/rootfs/metadata-sparse-copy-linux
./zig version | tee "$out/zig"
test "$(cat "$out/zig")" = 0.17.1
mkdir -p .zig-cache/tmp
test "$(stat -c %d .zig-cache/tmp)" = "$(stat -c %d "$TMPDIR")"
stat -f -c '%T %i' .zig-cache/tmp "$TMPDIR" >"$out/filesystem"
(cd "$old"; find . -type f -print | LC_ALL=C sort | xargs sha256sum) >"$out/mac-before.sha256"
cmp "$out/mac-before.sha256" "$out/prior/mac-before.sha256"
cmp "$new/expected.zon" "$out/prior/expected.zon"
# Real independent same-mount ordinary file extent admission.
python3 -I - <<'PY' >"$out/sparse-preflight.json"
import errno,os,tempfile,json
size=4194304
with tempfile.TemporaryDirectory() as root:
    fd=os.open(os.path.join(root,"source"),os.O_CREAT|os.O_EXCL|os.O_RDWR,0o600)
    try:
        assert os.pwrite(fd,b"head",0)==4 and os.pwrite(fd,b"tail",size-4)==4
        st=os.fstat(fd)
        try:
            hole=os.lseek(fd,0,os.SEEK_HOLE)
            data=os.lseek(fd,hole,os.SEEK_DATA)
        except OSError as error:
            if error.errno not in (errno.ENXIO,errno.EINVAL,errno.EOPNOTSUPP): raise
            print(json.dumps({"capable":False,"errno":error.errno}))
            raise SystemExit(77)
        capable=st.st_size==size and 0<hole<data<size and data-hole>size//2
        print(json.dumps({"size":st.st_size,"device":st.st_dev,"hole":hole,"data":data,"capable":capable}))
        if not capable: raise SystemExit(77)
    finally:
        os.close(fd)
PY
status=0
./zig build test-unit -Dmodule=rootfs -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe >"$out/zig-after.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$out/rootfs.status"
cat "$out/zig-after.log"
test "$status" = 0
grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux source gap ' "$out/zig-after.log"
grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux passed' "$out/zig-after.log"
status=0
./zig build test-xsh-contract -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe >"$out/registry.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$out/registry.status"
cat "$out/registry.log"
test "$status" = 0
(cd "$old"; find . -type f -print | LC_ALL=C sort | xargs sha256sum) >"$out/mac-after.sha256"
cmp "$out/mac-before.sha256" "$out/mac-after.sha256"
git diff --exit-code HEAD -- "$old"
test -z "$(git status --porcelain --untracked-files=all)"
printf '%s\n' rootfs-registry-mac-preserved >"$out/gate.complete"
