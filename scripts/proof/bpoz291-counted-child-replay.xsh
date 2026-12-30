##! Frozen BPOZ-291 direct child coverage probe. No product build or release action.

const RUST_SHA = "f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc"
const SOURCE_SHA = "f7a90285f6963a0cb9a59f2b990e05e167a35a196714ce04be077649ae895405"
const LEGACY_SHA = "df3e3d8c001941b8eae14a74b9e915d56935126189feef7beb6c0862b7583823"
const COUNTED_SHA = "54a8cf356364de4cb6ae176c28fc1905cf611c509b481069685ef4f9ff693ab7"

type Ran = {status: Int, stdout: Str, stderr: Str}

type Row = {kind: Str, key: Str}

type NegativeFixture = {label: Str, source: Str, helper: Str?}

type Observed = {ran: Ran, rows: List[Row], trace_present: Bool, other_present: Bool, source_sha256: Str}

proc must_hash(file: Path, sha: Str) {
  assert hash.sha256(file)?.hex() == sha, f"unexpected bytes: {file}"
  Ok()
}

proc run_one(binary: Path, root: Path, entry: Path, flags: Map[Str]) -> Result[Ran] {
  var environment: Map[Bytes] = {
    HOME: fp"{root}/home".bytes(),
    TMPDIR: fp"{root}/tmp".bytes(),
    LC_ALL: bytes.from_text("C"),
  }
  for key in flags.keys() { environment = environment.set(key, bytes.from_text(flags[key])) }
  let result = process.capture(
    process.command_argv(
      binary,
      [binary, entry],
      cwd: root,
      env: environment,
      env_clear: true,
      timeout: 30s,
    ),
  )?
  {status: result.status.shell_code()?, stdout: result.stdout as Str, stderr: result.stderr as Str}
}

pure file_identity(path: Str, entry: Path) -> Str {
  assert path == entry.display() or path == "child.xsh", f"foreign source identity: {path}"
  "child.xsh"
}

proc keys_json(row: Map[Any]) -> Result[Str] {
  let fields = collect {
    for key in row.keys() |> sort {
      yield json.encode(key)? + ":" + json.encode(row[key])?
    }
  }
  "{" + fields.join(separator: ",") + "}"
}

proc row_key(line: Str, entry: Path, source_sha: Str) -> Result[Row] {
  var row = json.decode(line)?.require(Map[Any])?
  let kind = row["kind"].require(Str)?
  var key_count = row.keys().len()
  for name in ["source_span", "definition_span"] {
    if name in row.keys() {
      var span = row[name].require(Map[Any])?
      key_count += span.keys().len()
      span = span.set("file", file_identity(span["file"].require()?, entry))
      row = row.set(name, keys_json(span)?)
    }
  }

  # Detect duplicate/lost JSON object members. These exact wire fixtures use
  # simple unescaped member names, including every nested span field.
  assert rx""""[a-z_]+"[ \t]*:""".find(line).len() == key_count, "duplicate, escaped or extra JSON member"
  if "file" in row.keys() {
    assert kind == "source.file"
    row = row.set("file", file_identity(row["file"].require()?, entry))
  }

  if "source_digest" in row.keys() {
    assert kind == "source.file" and row["source_digest"].require(Str)? == source_sha, "unbound source digest"
    row = row.remove("source_digest")
  }

  {kind: kind, key: keys_json(row)?}
}

proc decode_trace(raw: Str, entry: Path, source_sha: Str) -> Result[List[Row]] {
  assert raw.ends_with("\n"), "unterminated wire"
  let lines = raw.split("\n")
  [row_key(lines[i], entry, source_sha)? for i in range(lines.len() - 1)]
}

pure equal_keys(left: List[Row], right: List[Row]) -> Bool {
  ([row.key for row in left] |> sort) == ([row.key for row in right] |> sort)
}

pure legacy_causal(rows: List[Row], frozen: List[Row]) -> Bool {
  return false when rows.len() != 42 or frozen.len() != 42
  for i in range(12) { guard rows[i].key == frozen[i].key else { return false } }
  for i in range(24, 42) { guard rows[i].key == frozen[i].key else { return false } }
  var started = 0
  var called = 0
  var returned = 0
  var ended = 0
  for i in range(12, 24) {
    match rows[i].kind {
      "parallel.job.start" => started += 1
      "module.call" => called += 1
      "module.result" => returned += 1
      "parallel.job.end" => ended += 1
      else => return false
    }

    if started > 3 or called > started or returned > called or ended > returned or started - ended > 2 { return false }
  }

  started == 3 and called == 3 and returned == 3 and ended == 3
}

proc observe(binary: Path, work: Path, receipt: Path, source: Str, mode: Str, helper: Str?) -> Result[Observed] {
  work.mkdir()
  receipt.mkdir()
  fp"{work}/home".mkdir()
  fp"{work}/tmp".mkdir()
  let entry = work / "child.xsh"
  entry.write(source)
  if helper != null { fp"{work}/helper.xsh".write(helper) }
  let source_sha = hash.sha256(entry)?.hex()
  fp"{receipt}/child.xsh".write(entry.read_bytes()?)
  if helper != null { fp"{receipt}/helper.xsh".write(helper) }

  let traces = work / "trace"
  let other = work / "other-reader"
  var flags: Map[Str] = {}
  if mode == "empty-trace" {
    flags["XSH_COVERAGE_TRACE_DIR"] = ""
  } else if mode != "none" and mode != "marker-only" {
    flags["XSH_COVERAGE_TRACE_DIR"] = traces.display()
  }

  if mode == "counted-v1" {
    flags["XSH_COVERAGE_COUNTED_V1_DIR"] = traces.display()
  } else if mode == "stale-reader" or mode == "marker-only" {
    flags["XSH_COVERAGE_COUNTED_V1_DIR"] = other.display()
  } else if mode == "empty-reader" or mode == "empty-trace" {
    flags["XSH_COVERAGE_COUNTED_V1_DIR"] = ""
  }

  let ran = run_one(binary, work, entry, flags)?
  fp"{receipt}/stdout".write(ran.stdout)
  fp"{receipt}/stderr".write(ran.stderr)
  fp"{receipt}/status".write(f"{ran.status}\n")
  fp"{receipt}/invocation.json".write(
    json.encode({
      binary: binary.display(),
      cwd: work.display(),
      argument: entry.display(),
      trace_flags: flags,
      source_sha256: source_sha,
      mode: mode,
    })?,
  )
  assert hash.sha256(entry)?.hex() == source_sha, "child changed source after execution"
  let trace_present = traces.exists(follow_symlinks: false)?
  let other_present = other.exists(follow_symlinks: false)?
  let names = fs.children(work, ordered: true)? |> collect()
  fp"{receipt}/work-entries.json".write(json.encode([item.name for item in names])?)
  let allowed = ["child.xsh", "home", "tmp", "trace", "other-reader", @if helper != null { ["helper.xsh"] } else { [] }]
  assert names |> all .name in allowed, "unexpected workspace entry"
  var rows: List[Row] = []
  if trace_present {
    assert traces.kind(follow_symlinks: false)? == "dir", "trace path not a private directory"
    let children = fs.children(traces, ordered: true)? |> collect()
    fp"{receipt}/trace-inventory.json".write(json.encode([item.name for item in children])?)
    assert children.len() == 1, "receipt prefix, missing or extra trace entries"
    let item = children[0]
    assert item.kind == "file" and item.name.ends_with(".jsonl") and item.size <= 1048576, "trace is not one bounded regular JSONL"
    let trace_path = item.path
    assert trace_path.kind(follow_symlinks: false)? == "file", "trace substituted before reading"
    let trace_raw = trace_path.read_bytes()?
    fp"{receipt}/raw.jsonl".write(trace_raw)
    rows = decode_trace(trace_raw as Str, entry, source_sha)?
  }

  if mode != "none" and mode != "marker-only" {
    for dir in [work / "home", work / "tmp"] {
      assert (fs.children(dir)? |> collect()).is_empty(), "coverage wrote outside declared trace root"
    }
  }

  {ran: ran, rows: rows, trace_present: trace_present, other_present: other_present, source_sha256: source_sha}
}

pure wire_ok(actual: Observed, frozen: List[Row], legacy: Bool) -> Bool {
  actual.ran.status == 0 and actual.ran.stdout == "" and actual.ran.stderr == ""
    and actual.trace_present and ! actual.other_present and actual.source_sha256 == SOURCE_SHA
    and actual.rows.len() == frozen.len() and equal_keys(actual.rows, frozen)
    and actual.rows[0].kind == "source.file" and (! legacy or legacy_causal(actual.rows, frozen))
}

pure no_wire(actual: Observed) -> Bool {
  ! actual.trace_present and ! actual.other_present and actual.rows.is_empty()
}

proc replace_once(source: Str, original: Str, replacement: Str) -> Str {
  assert source.split(original).len() == 2, "source change must match one exact occurrence"
  source.replace(original, with: replacement)
}

proc gate(candidate: Path, rust: Path, fixture: Path, output: Path, revision: Str, candidate_sha: Str) {
  let candidate = candidate.resolve()?
  let rust = rust.resolve()?
  let fixture = fixture.resolve()?
  must_hash(candidate, candidate_sha)
  must_hash(rust, RUST_SHA)
  assert applet.current_exe()?.resolve()? == rust, "must run with the frozen b293 Rust interpreter"
  for binary in [candidate, rust] {
    let header = elf.inspect(binary)?
    assert header.class == "ELF64" and header.machine == "x86_64" and header.endian == "little" and header.needed.is_empty() and header.interpreter == ""
  }

  let head = run.capture --text git rev-parse HEAD
  let clean = run.capture --text git status --porcelain --untracked-files=all
  let host = run.capture --text uname -sm
  let version = run.capture --text $candidate --version
  assert head.status.ok and head.stdout.trim() == revision and clean.status.ok and clean.stdout == ""
  assert host.status.ok and host.stdout.trim() == "Linux x86_64" and version.status.ok and version.stdout.trim()
    .ends_with(f" ({revision})")
  assert ! output.exists()?
  let parent = fs.open_root(output.parent())?
  parent.mkdir(fp"{output.name()}".require()?, mode: 0o700)
  let output = output.resolve()?
  let fixture_child = fixture / "child.xsh.txt"
  must_hash(fixture_child, SOURCE_SHA)
  must_hash(fixture / "legacy.jsonl", LEGACY_SHA)
  must_hash(fixture / "stale-reader.jsonl", LEGACY_SHA)
  must_hash(fixture / "counted-v1.jsonl", COUNTED_SHA)
  let child = fixture_child.read_text()?
  assert child.byte_len() == 260
  let frozen_legacy = decode_trace(fp"{fixture}/legacy.jsonl".read_text()?, p"child.xsh", SOURCE_SHA)?
  let frozen_stale = decode_trace(fp"{fixture}/stale-reader.jsonl".read_text()?, p"child.xsh", SOURCE_SHA)?
  let frozen_counted = decode_trace(fp"{fixture}/counted-v1.jsonl".read_text()?, p"child.xsh", SOURCE_SHA)?
  assert frozen_legacy.len() == 42 and frozen_stale.len() == 42 and frozen_counted.len() == 28
  for name in ["child.xsh.txt", "legacy.jsonl", "stale-reader.jsonl", "counted-v1.jsonl"] {
    fp"{output}/{name}".write(fp"{fixture}/{name}".read_bytes()?)
  }

  let temp = fs.tempdir_in(output.parent())?
  defer { temp.close() }
  let work = temp.host_path()?
  var completed = []
  var checks: Map[Bool] = {}
  for mode in ["legacy", "stale-reader", "empty-reader", "counted-v1"] {
    let frozen = match mode {
      "stale-reader" => frozen_stale,
      "counted-v1" => frozen_counted,
      else => frozen_legacy,
    }
    let a = observe(rust, fp"{work}/{mode}-rust", fp"{output}/{mode}-rust", child, mode, null)?
    let b = observe(candidate, fp"{work}/{mode}-zig", fp"{output}/{mode}-zig", child, mode, null)?
    let valid = wire_ok(a, frozen, mode != "counted-v1") and wire_ok(b, frozen, mode != "counted-v1")
    checks[mode] = valid
    if valid { completed += [mode] }
  }

  let marker = observe(candidate, work / "marker-only", output / "marker-only", child, "marker-only", null)?
  checks["marker-only"] = marker.ran.status == 0 and marker.ran.stdout == "" and marker.ran.stderr == "" and no_wire(
    marker,
  )
  if checks["marker-only"] { completed += ["marker-only"] }
  let empty = observe(candidate, work / "empty-trace", output / "empty-trace", child, "empty-trace", null)?
  checks["empty-trace"] = empty.ran.status == 2 and empty.ran.stdout == "" and "empty child coverage trace directory" in empty.ran.stderr and no_wire(
    empty,
  )
  if checks["empty-trace"] { completed += ["empty-trace"] }

  let choice = "let n = 1\nif n == 1 { print sentinel } else { print never }\n"
  let imported = "use helper\nprint helper.answer()\n"
  let helper = "##! Fixture module.\n## Answer.\nexport pure answer() -> Str { \"sentinel\" }\n"
  let unsupported: List[NegativeFixture] = [
    {label: "unsupported-if", source: choice, helper: null},
    {label: "unsupported-import", source: imported, helper: helper},
  ]
  for item in unsupported {
    let a = observe(
      rust,
      fp"{work}/{item.label}-rust",
      fp"{output}/{item.label}-rust",
      item.source,
      "none",
      item.helper,
    )?
    let b = observe(
      candidate,
      fp"{work}/{item.label}-zig",
      fp"{output}/{item.label}-zig",
      item.source,
      "none",
      item.helper,
    )?
    let c = observe(
      candidate,
      fp"{work}/{item.label}-rich",
      fp"{output}/{item.label}-rich",
      item.source,
      "counted-v1",
      item.helper,
    )?
    let valid = a.ran.status == 0 and b.ran == a.ran and a.ran.stdout == "sentinel\n" and a.ran.stderr == "" and c.ran.status == 2 and c.ran.stdout == "" and no_wire(
      a,
    ) and no_wire(b) and no_wire(c)
    checks[item.label] = valid
    if valid { completed += [item.label] }
  }

  let failure_assert = replace_once(child, "[2, 2, 2]", "[3, 2, 2]")
  let failure_worker = replace_once(child, "unpack_be(b\"\\x01\", 1)? + value", "unpack_be(b\"\\x01\", 2)? + value")
  for item in [{label: "failed-assert", source: failure_assert}, {label: "failed-worker", source: failure_worker}] {
    let a = observe(rust, fp"{work}/{item.label}-rust", fp"{output}/{item.label}-rust", item.source, "none", null)?
    let b = observe(candidate, fp"{work}/{item.label}-zig", fp"{output}/{item.label}-zig", item.source, "none", null)?
    let c = observe(
      candidate,
      fp"{work}/{item.label}-rich",
      fp"{output}/{item.label}-rich",
      item.source,
      "counted-v1",
      null,
    )?
    let valid = a.ran.status != 0 and a.ran.status == b.ran.status and c.ran.status == b.ran.status and no_wire(a) and no_wire(
      b,
    ) and no_wire(c)
    checks[item.label] = valid
    if valid { completed += [item.label] }
  }

  fp"{output}/result.json".write(
    json.encode({
      source: revision,
      source_sha256: SOURCE_SHA,
      candidate_sha256: candidate_sha,
      reference_sha256: RUST_SHA,
      completed: completed,
      checks: checks,
      scope: "focused direct coverage wire; no failure-wire parity or shipping claim",
    })?,
  )
  assert completed.len() == 10
  Ok()
}

cli main(candidate: Path, rust: Path, fixture: Path, output: Path, revision: Str, candidate_sha: Str) {
  gate(candidate, rust, fixture, output, revision, candidate_sha)
}
