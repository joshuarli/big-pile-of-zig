##! Rebindable BPOZ-339 product replay; never builds, publishes or changes a pin.
##! Run only by explicit invocation after review. The candidate must be one exact
##! native AMD64 static product set from the clean checked-out revision.

type Ran = {status: Int, stdout: Str, stderr: Str}

type References = {b293: Ran, current: Ran}

type Row = {id: Str, source: Str, source_sha256: Str, actual_rust: References}

type B293 = {revision: Str, xsh: Str}

type Current = {revision: Str, xsh: Str, xsht: Str}

type ReferenceProducts = {b293: B293, current: Current}

type Oracle = {
  schema: Int,
  reference: ReferenceProducts,
  graph_sha256: Str,
  reduced_sha256: Str,
  graph_ids: List[Str],
  reduced_ids: List[Str],
  rows: List[Row],
  held_left_or_both: List[Str],
  strict_external_id: Str,
}

type Suite = {status: Int, selected: List[Str], outcomes: Map[Str], complete: Bool}

type Products = {zxsh: Str, zxsht: Str, helper: Str}

proc observe(program: Path, arguments: List[Str], cwd: Path, environment: Map[Str], limit: Duration) -> Result[Ran] {
  var process_env: Map[Bytes] = {}
  for key in environment.keys() {
    process_env = process_env.set(key, bytes.from_text(environment[key]))
  }

  let ran = process.capture(
    process.command_argv(
      program,
      [program, @arguments],
      cwd:,
      env: process_env,
      env_clear: true,
      timeout: limit,
    ),
  )?
  {status: ran.status.shell_code()?, stdout: ran.stdout as Str, stderr: ran.stderr as Str}
}

proc raw(dest: Path, result: Ran) {
  dest.mkdir()
  fp"{dest}/stdout".write(result.stdout)
  fp"{dest}/stderr".write(result.stderr)
  fp"{dest}/status".write(f"{result.status}\n")
  Ok()
}

proc require_digest(file: Path, expected: Str) {
  assert hash.sha256(file)?.hex() == expected, f"digest mismatch: {file}"
  Ok()
}

proc fresh_env(root: Path, interpreter: Path, runner: Path?) -> Result[Map[Str]] {
  root.mkdir()
  let bin = root / "bin"
  bin.mkdir()
  let home = root / "home"
  home.mkdir()
  let tmp = root / "tmp"
  tmp.mkdir()
  fp"{bin}/xsh".symlink(to: interpreter)
  if runner != null {
    fp"{bin}/xsht".symlink(to: runner)
  }

  {PATH: bin.display(), HOME: home.display(), TMPDIR: tmp.display(), LC_ALL: "C"}
}

pure normalized(result: Ran, root: Path) -> Ran {
  {
    status: result.status,
    stdout: result.stdout.replace(root.display(), with: "<FIXTURE>"),
    stderr: result.stderr.replace(root.display(), with: "<FIXTURE>"),
  }
}

proc suite(
  root: Path,
  output: Path,
  source: Path,
  names: List[Str],
  runner: Path,
  environment: Map[Str],
) -> Result[Suite] {
  root.mkdir()
  let tests = root / "tests"
  tests.mkdir()
  fp"{tests}/{source.name()}".write(source.read_bytes()?)
  output.mkdir()
  let ids = output / "ids.json"
  ids.write(json.encode(names)?)
  let events = output / "events.jsonl"
  let result = observe(
    runner,
    ["test", "--jobs", "1", "--exact-ids-file", ids.display(), "--events-jsonl", events.display()],
    root,
    environment,
    300s,
  )?
  raw(output / "run", result)
  if ! events.exists() {
    return Ok({status: result.status, selected: [], outcomes: {}, complete: false})
  }

  var selected = []
  var starts = []
  var outcomes: Map[Str] = {}
  var run_id = ""
  var finished = false
  var valid = true
  for line in events.read_lines()? {
    let event = json.decode(line)?.require(Map[Any])?
    if event.get("schema")?.require(Int)? != 1 or finished {
      valid = false
    }

    let identifier = event.get("run_id")?.require(Str)?
    let kind = event.get("event")?.require(Str)?
    if kind == "run_started" {
      if run_id != "" or identifier == "" { valid = false }
      run_id = identifier
      selected = event.get("selected")?.require(List[Str])?
    } else {
      if run_id == "" or identifier != run_id { valid = false }
      if kind == "case_started" {
        let id = event.get("case_id")?.require(Str)?
        if id in starts or ! (id in names) { valid = false }
        starts += [id]
      } else if kind == "case_finished" {
        let id = event.get("case_id")?.require(Str)?
        if ! (id in starts) or id in outcomes.keys() { valid = false }
        outcomes = outcomes.set(id, event.get("outcome")?.require()?)
      } else if kind == "run_finished" {
        finished = true
        if event.get("status")?.require(Int)? != result.status or event.get("completed")?.require(Int)? != names.len() or event.get(
          "selected",
        )?.require(Int)? != names.len() {
          valid = false
        }
      } else {
        valid = false
      }
    }
  }

  {
    status: result.status,
    selected: selected,
    outcomes: outcomes,
    complete: valid and finished and selected == names and starts.len() == names.len() and outcomes.len() == names.len(),
  }
}

pure passed(observed: Suite, ids: List[Str]) -> Bool {
  observed.complete and observed.status == 0 and [observed.outcomes.get(id) ?? "missing" for id in ids] == ["passed" for _ in ids]
}

proc main_gate(
  candidate: Path,
  reference_b293: Path,
  reference_current: Path,
  manifest: Path,
  graph: Path,
  reduced: Path,
  output: Path,
  revision: Str,
  expected: Products,
) {
  let cand = candidate.resolve()?
  let pinned = reference_b293.resolve()?
  let current = reference_current.resolve()?
  let graph = graph.resolve()?
  let reduced = reduced.resolve()?
  require_digest(manifest, "7e5389231b2f8b75d63099d8e53ab85ce8979904d94957e987691effdfbf356e")
  let oracle = json.decode(manifest.read_text()?)?.require_exact(Oracle)?
  assert oracle.schema == 1 and oracle.rows.len() == 21 and oracle.graph_ids.len() == 9 and oracle.reduced_ids.len() == 1
  assert ! output.exists()?, "evidence path already exists"
  let parent = fs.open_root(output.parent())?
  parent.mkdir(fp"{output.name()}".require()?, mode: 0o700)
  let output = output.resolve()?
  let zxsh = cand / "zxsh"
  let zxsht = cand / "zxsht"
  let helper = cand / "xsh-test-helper"
  require_digest(zxsh, expected.zxsh)
  require_digest(zxsht, expected.zxsht)
  require_digest(helper, expected.helper)
  require_digest(pinned, oracle.reference.b293.xsh)
  require_digest(current / "xsh", oracle.reference.current.xsh)
  require_digest(current / "xsht", oracle.reference.current.xsht)
  require_digest(graph, oracle.graph_sha256)
  require_digest(reduced, oracle.reduced_sha256)
  assert applet.current_exe()?.resolve()? == pinned, "use the exact frozen b293 Rust interpreter"
  let head = run.capture --text git rev-parse HEAD
  let clean = run.capture --text git status --porcelain --untracked-files=all
  assert head.status.ok and head.stdout.trim() == revision and clean.status.ok and clean.stdout == "", "candidate source checkout must be exact and clean"
  let machine = run.capture --text uname -sm
  assert machine.status.ok and machine.stdout.trim() == "Linux x86_64", "native AMD64 Linux required"
  for product in [zxsh, zxsht, helper, pinned, current / "xsh", current / "xsht"] {
    let header = elf.inspect(product)?
    assert header.class == "ELF64" and header.endian == "little" and header.machine == "x86_64" and header.interpreter == "" and header.needed.is_empty(), f"not a static AMD64 ELF: {product}"
  }

  fp"{output}/manifest.json".write(manifest.read_bytes()?)
  fp"{output}/module-graph.xsh".write(graph.read_bytes()?)
  fp"{output}/exact-shape-test.xsh".write(reduced.read_bytes()?)
  let version = observe(zxsh, ["--version"], cand, {}, 10s)?
  assert version.status == 0 and version.stdout.trim().ends_with(f" ({revision})"), "candidate interpreter revision mismatch"
  fp"{output}/identity.json".write(
    json.encode({
      revision: revision,
      host: machine.stdout.trim(),
      products: expected,
      graph: oracle.graph_sha256,
      reduced: oracle.reduced_sha256,
      b293: oracle.reference.b293,
      current: oracle.reference.current,
      version: version,
    })?,
  )

  let temporary = fs.tempdir_in(output.parent())?
  defer { temporary.close() }
  let work = temporary.host_path()?
  let rust_env = fresh_env(work / "b293", pinned, null)?
  let current_env = fresh_env(work / "current", current / "xsh", current / "xsht")?
  let zig_env = fresh_env(work / "candidate", zxsh, zxsht)?
  let direct = work / "direct"
  direct.mkdir()
  let direct_output = output / "direct"
  direct_output.mkdir()
  var exact = 0
  var reference_exact = 0
  var negative = 0
  var refused = 0
  let results: List[Any] = collect {
    for row in oracle.rows {
      assert rx"^[a-z][a-z-]*$".matches(row.id), "invalid control identifier"
      let source = fp"{direct}/{row.id}.xsh"
      source.write(row.source)
      require_digest(source, row.source_sha256)
      let entry = fp"{direct_output}/{row.id}"
      entry.mkdir()
      fp"{entry}/source.xsh".write(source.read_bytes()?)
      let b293 = observe(pinned, [source.display()], direct, rust_env, 30s)?
      let now = observe(current / "xsh", [source.display()], direct, current_env, 30s)?
      let zig = observe(zxsh, [source.display()], direct, zig_env, 30s)?
      raw(entry / "b293", b293)
      raw(entry / "current", now)
      raw(entry / "candidate", zig)
      let a = normalized(b293, direct)
      let b = normalized(now, direct)
      let c = normalized(zig, direct)
      let calibrated = a == row.actual_rust.b293 and b == row.actual_rust.current
      if calibrated { reference_exact += 1 }
      let matches = c == a and c == b
      if matches { exact += 1 }
      if row.actual_rust.b293.status != 0 {
        negative += 1
        if zig.status == row.actual_rust.b293.status and zig.stdout == "" { refused += 1 }
      }

      yield {
        id: row.id,
        source_sha256: row.source_sha256,
        calibrated: calibrated,
        matches: matches,
        b293: a,
        current: b,
        candidate: c,
      }
    }
  }
  fp"{output}/direct.json".write(
    json.encode({
      exact: exact,
      reference_exact: reference_exact,
      negative: negative,
      refused: refused,
      results: results,
      held_left_or_both: oracle.held_left_or_both,
    })?,
  )

  let rust_graph = suite(
    work / "rust-graph",
    output / "rust-graph",
    graph,
    oracle.graph_ids,
    current / "xsht",
    current_env,
  )?
  let zig_graph = suite(work / "zig-graph", output / "zig-graph", graph, oracle.graph_ids, zxsht, zig_env)?
  let rust_reduced = suite(
    work / "rust-reduced",
    output / "rust-reduced",
    reduced,
    oracle.reduced_ids,
    current / "xsht",
    current_env,
  )?
  let zig_reduced = suite(work / "zig-reduced", output / "zig-reduced", reduced, oracle.reduced_ids, zxsht, zig_env)?
  let graph_ok = passed(rust_graph, oracle.graph_ids) and passed(zig_graph, oracle.graph_ids)
  let reduced_ok = passed(rust_reduced, oracle.reduced_ids) and passed(zig_reduced, oracle.reduced_ids)
  let direct_ok = reference_exact == 21 and exact == 21 and negative == 12 and refused == 12
  let holds = if graph_ok and direct_ok and reduced_ok {
    []
  } else {
    ["inspect raw receipts; do not waive missing or different outcomes"]
  }
  fp"{output}/result.json".write(
    json.encode({
      direct_ok: direct_ok,
      graph_ok: graph_ok,
      reduced_ok: reduced_ok,
      rust_graph: rust_graph,
      zig_graph: zig_graph,
      rust_reduced: rust_reduced,
      zig_reduced: zig_reduced,
      strict_external_id: oracle.strict_external_id,
      holds: holds,
      qualification: "focused product only; native unit gates and consumer gates remain separate",
    })?,
  )
  assert direct_ok and graph_ok and reduced_ok, f"BPOZ-339 focused replay held: direct {exact}/21, graph {graph_ok}, reduced {reduced_ok}"
  Ok()
}

cli main(
  candidate: Path,
  reference_b293: Path,
  reference_current: Path,
  manifest: Path,
  graph: Path,
  reduced: Path,
  output: Path,
  revision: Str,
  zxsh_sha256: Str,
  zxsht_sha256: Str,
  helper_sha256: Str,
) {
  main_gate(
    candidate,
    reference_b293,
    reference_current,
    manifest,
    graph,
    reduced,
    output,
    revision,
    {zxsh: zxsh_sha256, zxsht: zxsht_sha256, helper: helper_sha256},
  )
}
