##! Qualify the versioned ReleaseSafe verification binaries on pinned Buildlib.
##! The Zig build acquires the pinned Rust products before running this gate.
const REVISION = "27b1edeac487e88a971552f7f458ea6c3d38c63a"
const RUST = "b29303014216eda9e3ec3625f37d1b89d9003c34"
const XSH_SHA = "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
const XSHT_SHA = "8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7"

type ProductDigests = {xsh: Str, xsht: Str}

type Provenance = {source: Str, build: Str, linkage: Str, target: Str, patch: Str, sha256: ProductDigests}

proc refuse(message: Str) {
  fail message
}

# Command substitution in the old gate removed trailing LF bytes only.
pure command_output(value: Str) -> Str {
  var text = value
  while text.ends_with("\n") { text = text.byte_slice(0, text.byte_len() - 1) }
  text
}

# POSIX sort treats a final newline as the record separator, not an extra row.
pure report_lines(text: Str) -> List[Str] {
  return [] when text == ""
  let lines = text.split("\n")
  return [lines[i] for i in range(lines.len() - 1)] when text.ends_with("\n")
  lines
}

pure report(rows: List[Str]) -> Str {
  return "" when rows.is_empty()
  rows.join(separator: "\n") + "\n"
}

pure checksum_row(digest: Str, path: Path) -> Str {
  let name = path.display()
  if "\\" in name or "\n" in name {
    return f"\\{digest}  {name.replace("\\", with: "\\\\").replace("\n", with: "\\n")}\n"
  }

  f"{digest}  {name}\n"
}

proc make_evidence(parent: Path) -> Result[Path, Error] {
  parent.mkdir()
  let name = f"zxsh-buildlib.{random.bytes(4)?.hex()}"
  let directory = fs.open_root(parent)?
  directory.mkdir(fp"{name}".require()?, mode: 0o700)
  Ok(fp"{parent}/{name}")
}

# The child installs one shared open file description for stdout and stderr,
# then replaces itself with the comparator. Separate redirections to the same
# path would lose ordering and could overwrite bytes.
proc compare_child(arguments: List[Str]) {
  guard arguments.len() == 8 else { return refuse("invalid comparator invocation") }
  let log = fp"{arguments[1]}"
  let xsh = fp"{arguments[2]}"
  let repo = fp"{arguments[3]}"
  let xsht = fp"{arguments[4]}"
  let candidate = fp"{arguments[5]}"
  let runner = fp"{arguments[6]}"
  let tmp = arguments[7]
  unix.redirect_fd(1, log, write: true)
  unix.dup_fd(1, 2)
  let compare = fp"{repo}/scripts/compare_zxsh.xsh"
  unix.exec(process.command_argv(xsh, [xsh, compare, p"--", xsh, xsht, candidate, runner], env: {TMPDIR: tmp}))
  refuse("comparator returned without replacing the process")
}

proc gate(arguments: List[Str]) {
  guard arguments.len() == 5 else {
    return refuse("usage: zxsh-buildlib-gate.xsh BUILDLIB_REPO ZXSH ZXSHT RUST_JSON RUST_ENV")
  }
  let repo = fp"{arguments[0]}".resolve()?
  let candidate = fp"{arguments[1]}".resolve()?
  let runner = fp"{arguments[2]}".resolve()?
  let source = run.capture --text git rev-parse HEAD
  return refuse("cannot read BPOZ revision") unless source.status.ok
  let revision = command_output(source.stdout)
  if ! fs.access(candidate, execute: true) or ! fs.access(runner, execute: true) {
    return refuse("missing executable candidate pair")
  }

  let head = run.capture --text git -C $repo rev-parse HEAD
  if ! head.status.ok or command_output(head.stdout) != REVISION { return refuse(f"Buildlib must be at {REVISION}") }
  let clean = run.capture --text git -C $repo status --porcelain --untracked-files=all
  if ! clean.status.ok or clean.stdout != "" { return refuse("Buildlib checkout must be clean") }
  let version = run.capture --text $candidate --version
  if ! version.status.ok or ! version.stdout.starts_with("xsh") or ! command_output(version.stdout).ends_with(
    f" ({revision})",
  ) {
    return refuse(f"expected candidate version {revision}")
  }

  let root = fs.cwd()?.resolve()?
  let tmp = make_evidence(fp"{root}/.work/tmp")?
  print --flush f"Buildlib evidence: {tmp}"
  let helper = fp"{runner.parent()}/xsh-test-helper"
  var checksum = ""
  for binary in [candidate, runner, helper] {
    checksum += checksum_row(hash.sha256(binary)?.hex(), binary)
  }

  fp"{tmp}/binaries.sha256".write(checksum)
  fp"{tmp}/revision".write(REVISION + "\n")

  # Preserve the bootstrap's exact receipt/content, but never evaluate its text.
  let json_path = fp"{tmp}/rust.json"
  let env_path = fp"{tmp}/rust.env"
  json_path.write(fp"{arguments[3]}".read_bytes()?)
  env_path.write(fp"{arguments[4]}".read_bytes()?)
  let metadata = json.decode(json_path.read_text()?)?.require_exact(Provenance)?
  if metadata.source != RUST or metadata.build != "release" or metadata.linkage != "static" or metadata.target != "x86_64-unknown-linux-musl" or metadata.patch != "none" or metadata.sha256.xsh != XSH_SHA or metadata.sha256.xsht != XSHT_SHA {
    return refuse(f"expected the Buildlib-pinned static Rust products at {RUST}")
  }

  let entries = report_lines(env_path.read_text()?)
  if entries.len() != 2 or ! entries[0].starts_with("XSH=/") or ! entries[1].starts_with("XSHT=/") {
    return refuse("invalid Buildlib runtime paths")
  }

  let xsh = fp"{entries[0].split("=", maxsplit: 1)[1]}"
  let xsht = fp"{entries[1].split("=", maxsplit: 1)[1]}"
  if ! fs.access(xsh, execute: true) or ! fs.access(xsht, execute: true) or hash.sha256(xsh)?.hex() != XSH_SHA or hash.sha256(
    xsht,
  )?.hex() != XSHT_SHA or applet.current_exe()?.resolve()? != xsh.resolve()? {
    return refuse(f"expected the Buildlib-pinned static Rust products at {RUST}")
  }

  let log = fp"{tmp}/comparison.log"
  let script = process.script_path()?.resolve()?
  let status = run.status $xsh $script -- --compare-child $log $xsh $repo $xsht $candidate $runner $tmp
  let code = status.shell_code()?
  fp"{tmp}/status".write(f"{code}\n")
  io.write_stdout_bytes(log.read_bytes()?)
  io.flush_stdout()

  # The pinned exception list must be entirely stale for this exact candidate;
  # never change its sources or accept fresh/missing differences.
  let summary = f"Buildlib {REVISION}: 579 of 579 native test cases and 10 of 10 commands match."
  var stale = []
  for line in report_lines(fp"{repo}/scripts/zxsh-differences.txt".read_text()?) {
    continue when line.trim() == "" or line.starts_with("#")
    stale += [f"GONE: {line.split("\t")[0]} now matches; remove it from scripts/zxsh-differences.txt"]
  }

  fp"{tmp}/expected-stale".write(report(stale))
  let expected_status = if stale.is_empty() { 0 } else { 1 }
  let expected = report([summary, @stale] |> sort)
  let observed = report(report_lines(log.read_text()?) |> sort)
  fp"{tmp}/expected-report".write(expected)
  fp"{tmp}/observed-report".write(observed)
  if code != expected_status or observed != expected {
    return refuse("incomplete, unexpected, or nonmatching comparison")
  }

  print $summary
  Ok()
}

let result = if ! args.is_empty() and args[0] == "--compare-child" { compare_child(args) } else { gate(args) }

match result {
  Ok(_) => exit 0
  Err(failure) => {
    eprint f"zxsh-buildlib: {failure.message}"
    exit 1
  }
}
