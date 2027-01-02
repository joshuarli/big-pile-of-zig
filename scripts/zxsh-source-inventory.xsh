#!/usr/bin/env xsh
##! Generate the source-only compatibility inventory from an exact XSH commit.
##! Run with the independent pinned Rust XSH, never the candidate ZXSH.
##! OUT must be a new directory: review the three files before replacing an
##! inventory. Native outcomes, receipts, and promotion are not handled here.

type Category = {prefix: Str, name: Str}
type Alias = {name: Str, target: Str}
type AliasFile = {aliases: List[Alias]}
type Inventory = {files: List[Str], snippets: List[Str], core: List[Str]}

const categories: List[Category] = [
  {prefix: "core/lib/", name: "core-lib"},
  {prefix: "core/tests/", name: "core-test"},
  {prefix: "core/", name: "core-command"},
  {prefix: "docs/snippets/", name: "snippet"},
  {prefix: "tests/fixtures/", name: "fixture"},
  {prefix: "tests/", name: "test"},
  {prefix: "stdlib/", name: "stdlib"},
  {prefix: "showcase/", name: "showcase"},
  {prefix: "examples/", name: "example"},
  {prefix: "dev/", name: "dev"},
  {prefix: "bench/", name: "bench"},
  {prefix: "formal/", name: "formal"},
  {prefix: "crates/", name: "crate-fixture"},
  {prefix: "tools/", name: "tool"},
]

pure category(path: Str) -> Str {
  for item in categories {
    if path.starts_with(item.prefix) {
      if item.name == "core-command" and "/" in path.byte_slice(item.prefix.byte_len()) { return "core-other" }
      return item.name
    }
  }
  "other"
}

pure sorted_unique(rows: List[Str]) -> List[Str] { rows |> sort() |> unique-by . }

pure split_lines(text: Str) -> List[Str] {
  let normalized = rx"\r\n|[\n\r\x0b\x0c\x1c-\x1e\x{85}\x{2028}\x{2029}]".replace(text, with: "\n")
  let parts = normalized.split("\n")
  if parts[-1] == "" { parts[0..parts.len() - 1] } else { parts }
}

proc interrupted(signal: Str) {
  process.set_signal_action(signal, "default")
  process.kill(process.current_pid()?, signal:)
  fail "signal did not terminate process"
}

proc check_interrupt() {
  let signals = unix.take_signals()?
  if ! signals.is_empty() { interrupted(signals[0]) }
}

proc git(repo: Path, words: List[Str]) -> Result[Str] {
  check_interrupt()
  let argv: NonEmpty[Str] = ["git", "-C", repo.display(), @words]
  # Private files avoid filling capture pipes while watching the owned child.
  let temporary = fs.tempdir()?
  defer { temporary.close() }
  let scratch = temporary.host_path()?
  let stdout = scratch / "stdout"
  let stderr = scratch / "stderr"
  let child = spawn run @argv > $stdout 2> $stderr ?
  let status = loop {
    let signals = unix.take_signals()?
    if ! signals.is_empty() {
      child.cancel(signal: "KILL")
      temporary.close()
      interrupted(signals[0])
    }
    if let done = process.wait_timeout([child], 50ms)? { break done.status }
  }
  let signals = unix.take_signals()?
  if ! signals.is_empty() {
    temporary.close()
    interrupted(signals[0])
  }
  fail f"git {words.join(" ")} failed: {stderr.read_text()?}" unless status.ok
  # Python subprocess text=True translates CRLF/CR to LF; require UTF-8.
  rx"\r\n|\r".replace(stdout.read_text()?, with: "\n")
}

pure platform_of(source: Str) -> Str {
  let first = source.split("\n", maxsplit: 1)[0]
  if first.starts_with("# platform: ") {
    rx"(?u)^[\s\x1c-\x1f]+|[\s\x1c-\x1f]+$".replace(first.byte_slice(12), with: "")
  } else { "any" }
}

pure snippet_kind(path: Str) -> Str {
  let parts = path.split("/")
  if "/rejected/" in path { "rejected" } else if parts[2] in ["tour", "spec", "guide"] and ! rx"(?u)^\d".matches(parts[-1]) { "support" } else { "example" }
}

pure diagnostic_codes(source: Str) -> Str {
  let marker = rx"# error: ([a-z0-9.-]+)"
  let codes = sorted_unique([marker.captures(found.text)[1] for found in marker.find(source)])
  if codes.is_empty() { "-" } else { codes.join(",") }
}

proc inventory(repo: Path, target: Str) -> Result[Inventory] {
  fail "target must be a full 40-hex Git commit" unless rx"^[0-9a-f]{40}$".matches(target)
  let actual = git(repo, ["rev-parse", "--verify", "--end-of-options", target + "^{commit}"])?.trim()
  fail "target does not identify its exact commit" unless actual == target
  let paths = [path for path in split_lines(git(repo, ["ls-tree", "-r", "--name-only", target])?) if path.ends_with(".xsh")]
  var files = []
  var snippets = []
  var core = []
  for path in paths {
    let source = git(repo, ["show", f"{target}:{path}"])?
    let kind = category(path)
    files += [f"{path}\t{kind}\t{platform_of(source)}"]
    if kind == "snippet" { snippets += [f"{path}\t{snippet_kind(path)}\t{diagnostic_codes(source)}"] }
    if kind == "core-command" {
      let name = path.split("/")[-1]
      # pathlib's stem leaves the single-dot name ".xsh" unchanged.
      let stem = if name == ".xsh" { name } else { rx"\.xsh$".replace(name, with: "") }
      core += [f"{stem}\t{path}\t-"]
    }
  }
  let aliases = json.decode(git(repo, ["show", f"{target}:core/aliases.json"])?)?.require(AliasFile)?
  for alias in aliases.aliases { core += [f"{alias.name}\tcore/{alias.target}.xsh\t{alias.target}"] }
  {files: sorted_unique(files), snippets: sorted_unique(snippets), core: sorted_unique(core)}
}

proc write_rows(out: Path, name: Str, header: Str, rows: List[Str]) {
  (out / name).write(header + "\n" + [row + "\n" for row in rows].join(""))
  print f"zxsh-inventory: {name}: {rows.len()} rows"
}

proc entry() -> Result[Int] {
  guard args.len() == 3 else {
    eprint "usage: zxsh-source-inventory.xsh XSH_REPOSITORY REVISION NEW_OUTPUT_DIRECTORY"
    return Ok(2)
  }
  let repo = fp"{args[0]}"
  let out = fp"{args[2]}"
  fail f"refusing existing output directory {out}" when out.exists()
  unix.signal_setup(["INT", "TERM"])
  let result = inventory(repo, args[1])?
  check_interrupt()
  # Do not create any outputs until every input has been read and validated.
  out.mkdir()
  write_rows(out, "files.tsv", "path\tcategory\tplatform", result.files)
  write_rows(out, "snippets.tsv", "path\tkind\texpected_codes", result.snippets)
  write_rows(out, "core.tsv", "name\tpath\talias_of", result.core)
  Ok(0)
}

match entry() {
  Ok(status) => exit status
  Err(failure) => {
    eprint f"zxsh-inventory: {failure.message}"
    exit 1
  }
}
