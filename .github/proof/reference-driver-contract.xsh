##! Verify the exact native reference runner's process contract against the original.
const triple = "x86_64-unknown-linux-musl"
const fixture = r"""#!/bin/sh
set -eu
[ "$#" = 3 ] && [ "$1" = test ] && [ "$2" = --events-jsonl ]
[ "$(id -u)" = 1000 ] && [ "$(id -g)" = 1000 ] && [ "$(id -G)" = 1000 ]
[ "$(umask)" = 0022 ]
[ "$HOME" = /home/compat ] && [ "$USER" = compat ] && [ "$LOGNAME" = compat ]
[ "$PWD" = "$(dirname "$TMPDIR")/xsh" ]
printf 'first\n'
printf 'second\n' >&2
printf 'uid=1000 gid=1000 groups=1000 umask=0022\n'
printf 'fourth\n' >&2
printf '{"fixture":"reference-process-contract"}\n' >"$3"
exit 7
"""
proc checked(argv: List[Str]) {
  let words = argv.require(NonEmpty[Str])?
  let status = run.status @words
  fail f"command failed: {argv.join(" ")}" unless status.ok
}

proc out(argv: List[Str]) -> Result[Str, Error] {
  let words = argv.require(NonEmpty[Str])?
  let result = run.capture --text @words
  fail f"command failed: {argv.join(" ")}: {result.stderr}" unless result.status.ok
  result.stdout
}

proc fresh(root: Path) {
  checked(["sudo", "install", "-d", "-o", out(["id", "-u"])?.trim(), root.display()])
  let binary = root / f"xsh/target/{triple}/verification/xsht"
  checked(["mkdir", "-p", binary.parent().display()])
  binary.write(fixture, mode: 0o755)
  binary.chmod(0o755)
}

pure docker(root: Path) -> List[Str] {
  ["docker", "run", "--rm", "--init", "--platform", "linux/amd64", "-v", f"{root}:{root}", "-w", f"{root}/xsh",
    "--security-opt", "apparmor=unconfined"]
}

proc main() {
  let reference = fp"{args[0]}"
  let candidate_source = fp"{args[1]}"
  let revision = "b29303014216eda9e3ec3625f37d1b89d9003c34"
  assert out(["git", "-C", reference.display(), "rev-parse", "HEAD"])?.trim() == revision
  let lock = (reference / "dev/images.lock").read_text()?.split("\n")
  assert lock[1] == hash.sha256(reference / "Dockerfile.test")?.hex()
  let image = lock[0]
  let root = p"/srv/zxsh-reference-driver-proof"
  let old = root / "baseline"
  let new = root / "candidate"
  fresh(old)
  fresh(new)
  let runtime = out(["readlink", "-f", f"/proc/{process.current_pid()?}/exe"])?.trim()
  assert hash.sha256(fp"{runtime}")?.hex() == "320386c570eb976376751a988435d2b76b1c0a0f914ffd6f67385d6ef5af68bd"
  let source = out(["realpath", candidate_source.display()])?.trim()
  let old_setup = r"""apk add --no-cache openssl=3.5.10-r0 >/dev/null; mkdir -p "$1/scratch"; chown -R 1000:1000 "$1"; exec setpriv --reuid 1000 --regid 1000 --groups 1000 env HOME=/home/compat USER=compat LOGNAME=compat TMPDIR="$1/scratch" sh -c 'umask 0022; "$1" test --events-jsonl "$2" >"$3" 2>&1 || echo "suite exit $?"' sh "$1/xsh/target/x86_64-unknown-linux-musl/verification/xsht" "$1/first.jsonl" "$1/first.log" """
  let prior = out([@docker(old), image, "sh", "-ec", old_setup, "sh", old.display()])?
  let actual = out([@docker(new), "-v", f"{runtime}:/reference-driver/xsh:ro", "-v", f"{source}:/reference-driver/reference.xsh:ro",
    image, "/reference-driver/xsh", "/reference-driver/reference.xsh", "native-inner", "/reference-driver", new.display(), "first"])?
  assert prior == "suite exit 7\n" and actual == prior
  let old_events = (old / "first.jsonl").read_text()?
  let new_events = (new / "first.jsonl").read_text()?
  assert old_events == "{\"fixture\":\"reference-process-contract\"}\n" and new_events == old_events
  let expected_log = "first\nsecond\nuid=1000 gid=1000 groups=1000 umask=0022\nfourth\n"
  assert (old / "first.log").read_text()? == expected_log
  assert (new / "first.log").read_text()? == expected_log
  for scope in [old, new] {
    let info = fs.stat(scope / "first.jsonl")?
    assert info.uid == 1000 and info.gid == 1000 and info.mode % 512 == 0o644
  }
  print f"native reference fixture: exact baseline/candidate event hash {hash.sha256(new / "first.jsonl")?.hex()}"
  print f"exact merged log hash {hash.sha256(new / "first.log")?.hex()}, raw status7, uid/gid/group1000, umask0022"
  print $expected_log
}
main()
