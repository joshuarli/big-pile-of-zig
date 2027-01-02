#!/usr/bin/env xsh
##! Compare two exact XSH revisions without changing either oracle.

type Options = {base: Str, head: Str, distance: Bool, json: Bool, replay: Str?, help: Bool}
type Oracle = {revision: Str, worktree: Str, xsht: Str}
enum SourceKind: Str { Added = "A", Modified = "M", Removed = "D", Renamed = "R", TypeChanged = "T" }
type SourceRow = {kind: SourceKind, status: Str, path: Str}
type SourceReport = {base: Int, head: Int, added: Int, modified: Int, removed: Int, renamed: Int, changes: List[SourceRow]}
type TestReport = {base: Int, head: Int, added: List[Str], removed: List[Str]}
type ApiReport = {base: Int, head: Int, added: List[Str], removed: List[Str], changed: List[Str]}
type HelpReport = {commands_added: List[Str], commands_removed: List[Str], help_changed: List[Str]}
type Replay = {log: Str, reproduced: Int, mismatched: Int, total: Int, mismatches: List[Str]}
type Commits = {ahead: Int, linear: Bool}
type Report = {schema: Int, base: Oracle, head: Oracle, commits: Commits, source_xsh: SourceReport, semantic_sources_changed: List[Str], native_tests: TestReport, api: ApiReport, xsht: HelpReport, foundation_replay: Replay?}
type Function = {name: Str}
type ApiModule = {name: Str, functions: List[Function]}
type Receiver = {name: Str, methods: List[Function]?}
type LanguageGroup = {name: Str, items: List[Str]}
type Summary = {modules: List[ApiModule], method_receivers: List[Receiver]?, records: List[Str]?, language_groups: List[LanguageGroup]?}
type ApiRow = {matches: List[Any]?}
type Capture = {code: Int, stdout: Str, stderr: Str}
type Pages = {names: List[Str], pages: Map[Str]}

pure lines(text: Str) -> List[Str] {
  return [] when text == ""
  let normalized = rx"\r\n|[\n\r\x0b\x0c\x1c-\x1e\x{85}\x{2028}\x{2029}]".replace(text, with: "\n")
  let parts = normalized.split("\n")
  if parts[-1] == "" { parts[0..parts.len() - 1] } else { parts }
}
pure unique_sorted(items: List[Str]) -> List[Str] { items |> sort() |> unique-by . }
pure difference(a: List[Str], b: List[Str]) -> List[Str] { [x for x in a if x not in b] |> unique_sorted(_) }
pure problem(message: Str) -> Error { error.failure(message) }
proc emit(text: Str) -> Result[Unit] {
  io.write_stdout(text)?
  io.flush_stdout()?
  Ok(())
}
proc output(text: Str) {
  emit(text) ?? { |failure| eprint "zxsh-drift: failed to write stdout"; exit 120 }
}

proc interrupted(signal: Str) {
  eprint "zxsh-drift: interrupted; no comparison written"
  io.flush_stderr()
  process.set_signal_action(signal, "default")
  process.kill(process.current_pid()?, signal:)
  fail "signal did not terminate process"
}
proc check_interrupt() {
  let signals = unix.take_signals()?
  if ! signals.is_empty() { interrupted(signals[0]) }
  Ok(())
}

# Redirect to private files instead of pipes, so a large oracle answer cannot
# deadlock while we watch both signals and the owned child.
proc command(root: Path, argv: List[Str], input = "", cwd: Path? = null) -> Result[Capture] {
  check_interrupt()
  let tmp = fs.tempdir()?
  defer { tmp.close() }
  let dir = tmp.host_path()?
  let stdin = dir / "stdin"
  let stdout = dir / "stdout"
  let stderr = dir / "stderr"
  stdin.write(input)
  let result = cd (cwd ?? root) {
    env ({LC_ALL: "C", TMPDIR: f"{root}/.work/tmp"}) {
      let child = spawn run @argv < $stdin > $stdout 2> $stderr ?
      let captured = loop {
        let signals = unix.take_signals()?
        if ! signals.is_empty() {
          child.cancel(signal: "KILL")
          tmp.close()
          interrupted(signals[0])
        }
        if let done = process.wait_timeout([child], 50ms)? {
          break Capture(code: done.status.shell_code()?, stdout: stdout.read_text()?, stderr: stderr.read_text()?)
        }
      }
      captured
    }?
  }?
  Ok(result)
}

proc require_command(root: Path, argv: List[Str], what: Str, input = "", cwd: Path? = null) -> Result[Str] {
  let output = command(root, argv, input, cwd)?
  if output.code != 0 {
    let detail = if output.stderr != "" { output.stderr.trim() } else { output.stdout.trim() }
    let suffix = if detail == "" { "" } else { ": " + lines(detail)[0] }
    return Err(problem(f"could not read {what}{suffix}"))
  }
  Ok(output.stdout)
}
proc git(root: Path, repo: Path, argv: List[Str]) -> Result[Str] {
  guard repo.exists() else { return Err(problem(f"XSH repository {repo} does not exist; set XSH_REPO")) }
  require_command(root, ["git", "-C", repo.display(), @argv], "git " + argv.join(separator: " "))
}
proc resolve(root: Path, repo: Path, spelling: Str) -> Result[Str] {
  let result = command(root, ["git", "-C", repo.display(), "rev-parse", "--verify", "--end-of-options", spelling + "^{commit}"])?
  return Err(problem(f"{spelling} is not a commit in {repo}")) when result.code != 0
  Ok(result.stdout.trim())
}
proc distance(root: Path, repo: Path, base: Str, head: Str) -> Result[Int] {
  let pin = resolve(root, repo, base)?
  let upstream = resolve(root, repo, head)?
  let merge = git(root, repo, ["merge-base", pin, upstream])?.trim()
  if merge != pin { return Err(problem(f"{pin} is not an ancestor of {upstream}. Inspect XSH history before retargeting")) }
  let count = git(root, repo, ["rev-list", "--count", f"{pin}..{upstream}"])?.trim() as Int
  output(f"{pin}..{upstream} {count} commits\n")
  if count >= 250 { return Err(problem("250-commit review threshold reached. Run the full comparison and qualify a new target")) }
  Ok(0)
}
proc oracle(root: Path, revision: Str) -> Result[Oracle] {
  let tree = root / ".work" / "tmp" / "xsh-oracle" / f"rev-{revision}"
  if ! tree.exists() or ! tree.resolve()?.is_dir() { return Err(problem(f"missing exact oracle worktree {tree}; create it before comparing {revision}")) }
  let head = require_command(root, ["git", "-C", tree.display(), "rev-parse", "HEAD"], f"HEAD of {tree}")?.trim()
  if head != revision { return Err(problem(f"{tree} is at {head}, not the requested exact revision {revision}")) }
  let dirty = require_command(root, ["git", "-C", tree.display(), "status", "--porcelain", "--untracked-files=no"], f"cleanliness of {tree}")?
  return Err(problem(f"{tree} has tracked local changes")) when dirty != ""
  let host = system.uname()?
  let triple = if host.sysname == "Linux" and host.machine == "x86_64" { "x86_64-unknown-linux-musl" } else if host.sysname == "Linux" and host.machine in ["arm64", "aarch64"] { "aarch64-unknown-linux-musl" } else if host.sysname == "Darwin" and host.machine == "arm64" { "aarch64-apple-darwin" } else { return Err(problem(f"no zxsh oracle build layout is known for {host.sysname} {host.machine}")) }
  let xsht = tree / "target" / triple / "verification" / "xsht"
  if ! xsht.exists() or ! xsht.resolve()?.is_file() { return Err(problem(f"missing verification xsht at {xsht}; build the exact oracle before comparing")) }
  Ok({revision: revision, worktree: tree.display(), xsht: xsht.display()})
}
proc tool(root: Path, item: Oracle, argv: List[Str], input = "") -> Result[Str] {
  require_command(root, [item.xsht, @argv], f"xsht {argv.join(separator: " ")} at {item.revision}", input, cwd: fp"{item.worktree}")
}

proc api_items(root: Path, item: Oracle) -> Result[Map[Str]] {
  let summary = json.decode(tool(root, item, ["api", "summary", "--format", "jsonl"])?)?.require(Summary)?
  let selectors: List[Str] = collect {
    for module in summary.modules {
      yield f"module:{module.name}"
      for function in module.functions { yield f"api:{module.name}.{function.name}" }
    }
    for receiver in summary.method_receivers ?? [] {
      let name = if receiver.name in ["Path constructor", "Path methods"] { "Path" } else { receiver.name }
      for method in receiver.methods ?? [] {
        yield f"method:{name}.{method.name}" unless method.name.starts_with("constructor -> ")
      }
    }
    for record in summary.records ?? [] { yield f"record:{record}" }
    for group in summary.language_groups ?? [] {
      for language_item in group.items { yield f"language:{group.name}.{language_item}" }
    }
  }
  let query = unique_sorted(selectors).join(separator: "\n") + "\n"
  let output = tool(root, item, ["api", "--stdin", "--strict", "--format", "jsonl", "--details", "full"], query)?
  var items: Map[Str] = {}
  for line in lines(output) {
    let row = json.decode(line)?.require(ApiRow)?
    for match_item in row.matches ?? [] {
      let id = json.get(match_item, ["id"])?.require(Str)?
      items[id] = json.encode(match_item, ensure_ascii: true)?
    }
  }
  if items.is_empty() { return Err(problem(f"xsht api at {item.revision} returned no comparable items")) }
  Ok(items)
}
proc api_compare(root: Path, base: Oracle, head: Oracle) -> Result[ApiReport] {
  let left = api_items(root, base)?
  let right = api_items(root, head)?
  let left_ids = left.keys()
  let right_ids = right.keys()
  let common = [id for id in left_ids if id in right_ids]
  let changed = [id for id in common if left[id] != right[id]] |> sort()
  Ok({base: left_ids.len(), head: right_ids.len(), added: difference(right_ids, left_ids), removed: difference(left_ids, right_ids), changed: changed})
}
proc test_ids(root: Path, item: Oracle) -> Result[List[Str]] {
  let ids = json.decode(tool(root, item, ["test", "--list-json"])?)?.require(List[Str])?
  Ok(unique_sorted(ids))
}
proc help_pages(root: Path, item: Oracle) -> Result[Pages] {
  let top = tool(root, item, ["--help"])?
  let names = unique_sorted(collect {
    for line in lines(top) {
      let found = rx"^([a-z][a-z-]*) — ".captures(line)
      yield found[1] unless found.is_empty()
    }
  })
  var pages: Map[Str] = {"--help": top}
  for name in names {
    let result = command(root, [item.xsht, "help", name], cwd: fp"{item.worktree}")?
    if result.code == 0 { pages[name] = result.stdout }
  }
  Ok({names: names, pages: pages})
}
proc source_changes(root: Path, repo: Path, base: Str, head: Str) -> Result[SourceReport] {
  let diff = git(root, repo, ["diff", "--name-status", base, head, "--", "*.xsh"])?
  var added = 0
  var modified = 0
  var removed = 0
  var renamed = 0
  let rows: List[SourceRow] = collect {
    for line in lines(diff) {
      let parts = line.split("\t")
      let status = parts[0]
      let kind = status.byte_slice(0, 1).require(SourceKind) ?? { |failure|
        return Err(problem(f"git diff returned an unrecognized file-change status '{status}'"))
      }
      match kind {
        Added => { added += 1 }
        Modified => { modified += 1 }
        Removed => { removed += 1 }
        Renamed => { renamed += 1 }
        TypeChanged => {}
      }

      yield {kind: kind, status: status, path: parts[-1]}
    }
  }
  let before = git(root, repo, ["ls-tree", "-r", "--name-only", base])? |> lines(_)
  let after = git(root, repo, ["ls-tree", "-r", "--name-only", head])? |> lines(_)
  Ok({base: [p for p in before if p.ends_with(".xsh")].len(), head: [p for p in after if p.ends_with(".xsh")].len(), added: added, modified: modified, removed: removed, renamed: renamed, changes: rows})
}
proc replay(path: Path) -> Result[Replay] {
  if ! path.exists() or ! path.resolve()?.is_file() { return Err(problem(f"foundation replay log {path} does not exist")) }
  let content = path.read_bytes()?.decode_lossy()
  let ok = [line.byte_slice(3).trim() for line in lines(content) if line.starts_with("ok ")]
  let mismatches = [line.byte_slice(9).trim() for line in lines(content) if line.starts_with("MISMATCH ")]
  Ok({log: path.display(), reproduced: ok.len(), mismatched: mismatches.len(), total: ok.len() + mismatches.len(), mismatches: mismatches})
}
proc compare(root: Path, repo: Path, options: Options) -> Result[Report] {
  let base_revision = resolve(root, repo, options.base)?
  let head_revision = resolve(root, repo, options.head)?
  if base_revision == head_revision { return Err(problem("base and head resolve to the same revision")) }
  let base = oracle(root, base_revision)?
  let head = oracle(root, head_revision)?
  let merge = git(root, repo, ["merge-base", base_revision, head_revision])?.trim()
  let ahead = git(root, repo, ["rev-list", "--count", f"{base_revision}..{head_revision}"])?.trim() as Int
  let left_tests = test_ids(root, base)?
  let right_tests = test_ids(root, head)?
  let left_help = help_pages(root, base)?
  let right_help = help_pages(root, head)?
  let common = [name for name in left_help.names if name in right_help.names]
  # A failed help query is absent, not an empty successful page.
  let changed = [name for name in [@common, "--help"] if ((name in left_help.pages) != (name in right_help.pages)) or ((left_help.pages.get(name) ?? "") != (right_help.pages.get(name) ?? ""))] |> unique_sorted(_)
  let source = source_changes(root, repo, base_revision, head_revision)?
  let semantic = git(root, repo, ["diff", "--name-only", base_revision, head_revision, "--", "src/sema", "src/syntax", "src/runtime", "crates/xsh-registry", "formal/Xsh"])? |> lines(_)
  let api = api_compare(root, base, head)?
  let replay_result = if let path = options.replay { replay(fp"{path}")? } else { null }
  Ok({schema: 1, base: base, head: head, commits: {ahead: ahead, linear: merge == base_revision}, source_xsh: source, semantic_sources_changed: semantic, native_tests: {base: left_tests.len(), head: right_tests.len(), added: difference(right_tests, left_tests), removed: difference(left_tests, right_tests)}, api: api, xsht: {commands_added: difference(right_help.names, left_help.names), commands_removed: difference(left_help.names, right_help.names), help_changed: changed}, foundation_replay: replay_result})
}

pure group_text(ids: List[Str]) -> Str {
  var groups: Map[Int] = {}
  for id in ids {
    let area = id.split("/", maxsplit: 1)[0]
    groups[area] = (groups.get(area) ?? 0) + 1
  }
  let parts: List[Str] = collect {
    for area in groups.keys() { yield f"'{area}': {groups[area]}" }
  }
  "{" + parts.join(separator: ", ") + "}"
}
pure joined_or_none(items: List[Str]) -> Str {
  if items.is_empty() { "none" } else { items.join(separator: ", ") }
}
pure text_report(report: Report) -> Str {
  let {source_xsh: source, native_tests: tests, api, xsht, ..} = report
  var output = [
    f"zxsh-drift: {report.base.revision} -> {report.head.revision} ({report.commits.ahead} commits)",
    f"source .xsh: {source.base} -> {source.head} (+{source.added} added, {source.modified} modified, {source.removed} removed, {source.renamed} renamed)",
    f"semantic sources: {report.semantic_sources_changed.len()} files changed",
    f"native tests: {tests.base} -> {tests.head} (+{tests.added.len()}, -{tests.removed.len()}); added by area {group_text(tests.added)}",
    f"api export: {api.base} -> {api.head} (+{api.added.len()}, -{api.removed.len()}, {api.changed.len()} changed)",
    f"xsht commands: +{xsht.commands_added.len()}, -{xsht.commands_removed.len()}; help changed: {joined_or_none(xsht.help_changed)}",
  ]
  if ! api.added.is_empty() { output += ["api added: " + api.added.join(separator: ", ")] }
  if ! api.removed.is_empty() { output += ["api removed: " + api.removed.join(separator: ", ")] }
  if ! api.changed.is_empty() { output += [f"api changed: {api.changed.len()} ids; query either xsht api for details"] }
  if let evidence = report.foundation_replay {
    output += [f"foundation replay: {evidence.reproduced}/{evidence.total} reproduced; mismatches: {joined_or_none(evidence.mismatches)}"]
  } else { output += ["foundation replay: not supplied; pass --replay ORACLE.log after scripts/xsh-oracle.sh check"] }
  if ! report.commits.linear { output += ["warning: base is not an ancestor of head; inspect the comparison before batching"] }
  output.join(separator: "\n") + "\n"
}

pure usage() -> Str {
  "usage: zxsh-drift.xsh [-h] [--base BASE] [--head HEAD] [--check-distance]\n                     [--replay REPLAY] [--json]"
}
pure help(base: Str) -> Str {
  f"""{usage()}

Compare the pinned XSH compatibility target with a later XSH revision.

options:
  -h, --help        show this help message and exit
  --base BASE       base revision (default: the pinned target
                    {base})
  --head HEAD       head revision (default: origin/master in XSH_REPO)
  --check-distance  Git only. Exit 1 on divergence or 250 or more new commits
  --replay REPLAY   xsh-oracle.sh check log to classify against recorded
                    foundation observations
  --json            write one stable schema-1 JSON object to stdout

examples:
  scripts/qualification-xsh.sh scripts/zxsh-drift.xsh
  scripts/qualification-xsh.sh scripts/zxsh-drift.xsh --check-distance
  scripts/qualification-xsh.sh scripts/zxsh-drift.xsh --head origin/master --replay .work/tmp/xsh-oracle-check.log
  scripts/qualification-xsh.sh scripts/zxsh-drift.xsh --base 065c8f98 --head 1cfc3c26 --json

exit status: 0 comparison produced, 1 missing or inconsistent input,
2 usage error. Only --check-distance fails for drift.
Ctrl-C or SIGTERM stops the current oracle query, kills the child it started,
writes no partial report, and exits by that signal."""
}
proc parse(default_base: Str, argv: List[Str]) -> Result[Options] {
  var base = default_base
  var head = "origin/master"
  var check_only = false
  var json = false
  var replay_path = null
  var unknown = ""
  var positional = false
  var i = 0
  while i < argv.len() {
    let word = argv[i]
    if word == "--" and ! positional {
      positional = true
      if unknown != "" { unknown += " " }
      unknown += word
      i += 1
      continue
    }
    let pair = word.split("=", maxsplit: 1)
    let spelling = pair[0]
    let choices = [name for name in ["--help", "--base", "--head", "--check-distance", "--replay", "--json"] if spelling.starts_with("--") and name.starts_with(spelling)]
    if ! positional and choices.len() > 1 {
      return Err(problem(f"ambiguous option: {spelling} could match {choices.join(separator: ", ")}"))
    }
    let option = if ! positional and choices.len() == 1 { choices[0] } else if ! positional and spelling == "-h" { "--help" } else { spelling }
    if ! positional and option == "--help" {
      if pair.len() > 1 { return Err(problem(f"argument -h/--help: ignored explicit argument '{pair[1]}'")) }
      return Ok({base: base, head: head, distance: check_only, json: json, replay: replay_path, help: true})
    } else if ! positional and (option == "--check-distance" or option == "--json") {
      if pair.len() > 1 { return Err(problem(f"argument {option}: ignored explicit argument '{pair[1]}'")) }
      if option == "--check-distance" { check_only = true } else { json = true }
    } else if ! positional and option in ["--base", "--head", "--replay"] {
      var value = ""
      if pair.len() > 1 { value = pair[1] } else {
        i += 1
        if i >= argv.len() or (argv[i].starts_with("-") and ! rx"^-[0-9]+([.][0-9]*)?$".matches(argv[i])) { return Err(problem(f"argument {option}: expected one argument")) }
        value = argv[i]
      }
      if option == "--base" { base = value } else if option == "--head" { head = value } else { replay_path = value }
    } else {
      if unknown != "" { unknown += " " }
      unknown += word
    }
    i += 1
  }
  return Err(problem("unrecognized arguments: " + unknown)) when unknown != ""
  if check_only and (json or replay_path != null) { return Err(problem("--check-distance cannot be combined with --json or --replay")) }
  Ok({base: base, head: head, distance: check_only, json: json, replay: replay_path, help: false})
}
proc entry() -> Result[Int] {
  let root = process.script_path()?.resolve()?.parent().parent()
  let pins = json.read(root / "apps" / "zxsh" / "compat" / "pins.json")?
  let default_base = json.get(pins, ["target"])?.require(Str)?
  let options = parse(default_base, args) ?? {
    eprint (usage())
    eprint f"zxsh-drift.xsh: error: {.message}"
    return Ok(2)
  }
  if options.help {
    output(help(default_base) + "\n")
    return Ok(0)
  }
  let repo = fp"{e"XSH_REPO" ?? e"HOME"? + "/repos/laputa-systems/xsh"}"
  unix.signal_setup(["INT", "TERM"])
  let result = if options.distance { distance(root, repo, options.base, options.head) } else {
    let report = compare(root, repo, options)?
    check_interrupt()
    if options.json { output(json.encode(report, ensure_ascii: true)? + "\n") } else { output(text_report(report)) }
    Ok(0)
  }
  result
}
match entry() {
  Ok(status) => exit status
  Err(failure) => {
    eprint f"zxsh-drift: error: {failure.message}"
    exit 1
  }
}
