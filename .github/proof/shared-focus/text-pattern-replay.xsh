##! Inert BPOZ-301 text-pattern focused product replay. No build, promotion, or pin update.
##! Invoke only from the coordinator's admitted shared graph, with the frozen b293 products.
const MANIFEST_SHA = "7f96d21f1aacaa4ad8857177c6fcd7e38bbd289021ccba5caec61367a6f8bdf3"
const B293 = "b29303014216eda9e3ec3625f37d1b89d9003c34"
const TEXT_SOURCE = "6787732fced727c883b889e1a6ace2e22cb9ef80"

type Ran = {status: Int, stdout: Str, stderr: Str}
type Products = {zxsh: Str, zxsht: Str, helper: Str}
type Reference = {revision: Str, xsh: Str, xsht: Str, helper: Str, fixture: Str, fixture_blob: Str, fixture_sha256: Str}
type ControlUnit = {source: Str, name: Str, group: Str, compiled: Str}
type Row = {id: Str, label: Str, source: Str, sha256: Str, expected: Ran}
type LintRow = {id: Str, source: Str, sha256: Str, notes: Int, disposition: Str}
type Manifest = {
  schema: Int,
  text_source: Str,
  tree: Str,
  reference: Reference,
  native_ids: List[Str],
  paired_ids: List[Str],
  units: List[ControlUnit],
  direct: List[Row],
  holds: List[Row],
  lint: List[LintRow],
  cache_row: Str,
}
type FileHash = {name: Str, sha256: Str, size: Int}
type Direct = {id: Str, calibrated: Bool, matched: Bool, status: Int}
type NativeSuite = {status: Int, selected: List[Str], outcomes: Map[Str], complete: Bool}
type LintArm = {quiet: Ran, selected: Ran, fixed: Ran, unchanged: Bool}
type LintResult = {id: Str, disposition: Str, calibrated: Bool, matched: Bool, rust_notes: Int, candidate_notes: Int, unchanged: Bool}

proc must_hash(file: Path, sha: Str) {
  assert hash.sha256(file)?.hex() == sha, f"changed bytes: {file}"
  Ok()
}

proc observe(binary: Path, args: List[Str], cwd: Path, environment: Map[Str], limit: Duration = 30s) -> Result[Ran] {
  var process_env: Map[Bytes] = {}
  for key in environment.keys() { process_env = process_env.set(key, bytes.from_text(environment[key])) }
  let result = process.capture(
    process.command_argv(binary, [binary, @args], cwd:, env: process_env, env_clear: true, timeout: limit),
  )?
  {status: result.status.shell_code()?, stdout: result.stdout as Str, stderr: result.stderr as Str}
}

proc raw(root: Path, result: Ran) {
  root.mkdir()
  fp"{root}/stdout".write(result.stdout)
  fp"{root}/stderr".write(result.stderr)
  fp"{root}/status".write(f"{result.status}\n")
  Ok()
}

proc fresh_env(root: Path, interpreter: Path, runner: Path, helper: Path) -> Result[Map[Str]] {
  root.mkdir()
  let bin = root / "bin"
  bin.mkdir()
  fp"{root}/home".mkdir()
  fp"{root}/tmp".mkdir()
  fp"{bin}/xsh".symlink(to: interpreter)
  fp"{bin}/xsht".symlink(to: runner)
  fp"{bin}/xsh-test-helper".symlink(to: helper)
  {PATH: bin.display(), HOME: fp"{root}/home".display(), TMPDIR: fp"{root}/tmp".display(), LC_ALL: "C", XSH_PREPARED_CACHE: "off"}
}

pure normalized(result: Ran, source: Path) -> Ran {
  # Only the particular authenticated input path is normalized. Diagnostics,
  # status, stdout, line/column markers and every other byte remain strict.
  {status: result.status, stdout: result.stdout.replace(source.display(), with: "<SOURCE>"), stderr: result.stderr.replace(source.display(), with: "<SOURCE>")}
}

proc direct_row(row: Row, work: Path, receipt: Path, rust: Path, zxsh: Path, rust_env: Map[Str], zig_env: Map[Str]) -> Result[Direct] {
  assert rx"^[a-z][a-z0-9-]*$".matches(row.id)
  work.mkdir()
  receipt.mkdir()
  let entry = work / "case.xsh"
  entry.write(row.source)
  must_hash(entry, row.sha256)
  fp"{receipt}/source.xsh".write(entry.read_bytes()?)
  let a = observe(rust, [entry.display()], work, rust_env)?
  raw(receipt / "rust", a)
  must_hash(entry, row.sha256)
  let b = observe(zxsh, [entry.display()], work, zig_env)?
  raw(receipt / "candidate", b)
  must_hash(entry, row.sha256)
  let calibrated = normalized(a, entry) == row.expected
  let matched = normalized(b, entry) == normalized(a, entry)
  fp"{receipt}/comparison.json".write(json.encode({id: row.id, expected: row.expected, calibrated: calibrated, matched: matched, rust: normalized(a, entry), candidate: normalized(b, entry), source_sha256: row.sha256})?)
  {id: row.id, calibrated: calibrated, matched: matched, status: b.status}
}

proc native_suite(root: Path, receipt: Path, original: Path, fixture_sha: Str, names: List[Str], runner: Path, environment: Map[Str]) -> Result[NativeSuite] {
  root.mkdir()
  receipt.mkdir()
  fp"{root}/tests".mkdir()
  fp"{root}/tests/xsh".mkdir()
  let source = fp"{root}/tests/xsh/string-patterns.xsh"
  source.write(original.read_bytes()?)
  must_hash(source, fixture_sha)
  let ids = receipt / "ids.json"
  ids.write(json.encode(names)?)
  let events = receipt / "events.jsonl"
  let result = observe(runner, ["test", "--jobs", "1", "--exact-ids-file", ids.display(), "--events-jsonl", events.display()], root, environment, 180s)?
  raw(receipt / "run", result)
  must_hash(source, fixture_sha)
  if ! events.exists(follow_symlinks: false)? { return Ok({status: result.status, selected: [], outcomes: {}, complete: false}) }
  assert events.kind(follow_symlinks: false)? == "file"
  var selected: List[Str] = []
  var starts: List[Str] = []
  var outcomes: Map[Str] = {}
  var run_id = ""
  var finished = false
  var valid = true
  for line in events.read_lines()? {
    let event = json.decode(line)?.require(Map[Any])?
    if event.get("schema")?.require(Int)? != 1 or finished { valid = false }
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
        outcomes = outcomes.set(id, event.get("outcome")?.require(Str)?)
      } else if kind == "run_finished" {
        finished = true
        if event.get("status")?.require(Int)? != result.status or event.get("completed")?.require(Int)? != names.len() or event.get("selected")?.require(Int)? != names.len() or event.get("reason")? != null { valid = false }
      } else { valid = false }
    }
  }
  {status: result.status, selected: selected, outcomes: outcomes, complete: valid and finished and (selected |> sort) == (names |> sort) and (starts |> sort) == (names |> sort) and outcomes.len() == names.len()}
}

pure native_passed(observed: NativeSuite, ids: List[Str]) -> Bool {
  observed.complete and observed.status == 0 and [observed.outcomes.get(id) ?? "missing" for id in ids] == ["passed" for _ in ids]
}

proc cache_inventory(cache: Path) -> Result[List[FileHash]] {
  let children = fs.children(cache, ordered: true)? |> collect()
  let found: List[FileHash] = collect {
    for child in children {
      assert child.kind == "file" and child.path.kind(follow_symlinks: false)? == "file" and child.size <= 67108864, "unexpected cache entry"
      yield {name: child.name, sha256: hash.sha256(child.path)?.hex(), size: child.size}
    }
  }
  found
}

proc cache_profile(path: Path, output: Path) -> Result[Str] {
  assert path.kind(follow_symlinks: false)? == "file"
  let bytes = path.read_bytes()?
  output.write(bytes)
  let profile = json.decode(bytes as Str)?.require(Map[Any])?
  profile["cache_status"].require(Str)?
}

proc cache_replay(row: Row, root: Path, receipt: Path, rust: Path, zxsh: Path, rust_env: Map[Str], zig_env: Map[Str]) -> Result[Bool] {
  root.mkdir()
  receipt.mkdir()
  let entry = root / "cache.xsh"
  entry.write(row.source)
  must_hash(entry, row.sha256)
  fp"{receipt}/source.xsh".write(entry.read_bytes()?)
  let reference = observe(rust, [entry.display()], root, rust_env)?
  raw(receipt / "rust-off", reference)
  let cache = root / "cache"
  let cache_parent = fs.open_root(root)?
  defer { cache_parent.close() }
  cache_parent.mkdir(p"cache".require()?, mode: 0o700)
  assert cache.metadata()?.mode.bit_and(0o7777) == 0o700, "prepared cache must be private"
  assert (fs.children(cache)? |> collect()).is_empty()
  let off_profile = root / "off.json"
  let off = observe(zxsh, [entry.display()], root, zig_env.set("ZXSH_PREP_PROFILE_FILE", off_profile.display()))?
  raw(receipt / "candidate-off", off)
  let off_status = cache_profile(off_profile, receipt / "off-profile.json")?
  assert (fs.children(cache)? |> collect()).is_empty()
  let cold_profile = root / "cold.json"
  let cold = observe(zxsh, [entry.display()], root, zig_env.set("XSH_PREPARED_CACHE", cache.display()).set("ZXSH_PREP_PROFILE_FILE", cold_profile.display()))?
  raw(receipt / "candidate-cold", cold)
  let cold_status = cache_profile(cold_profile, receipt / "cold-profile.json")?
  let before = cache_inventory(cache)?
  fp"{receipt}/cold-cache.json".write(json.encode(before)?)
  let warm_profile = root / "warm.json"
  let warm = observe(zxsh, [entry.display()], root, zig_env.set("XSH_PREPARED_CACHE", cache.display()).set("ZXSH_PREP_PROFILE_FILE", warm_profile.display()))?
  raw(receipt / "candidate-unchanged", warm)
  let warm_status = cache_profile(warm_profile, receipt / "warm-profile.json")?
  let after = cache_inventory(cache)?
  fp"{receipt}/warm-cache.json".write(json.encode(after)?)
  must_hash(entry, row.sha256)
  let ok = normalized(reference, entry) == row.expected and normalized(off, entry) == row.expected and normalized(cold, entry) == row.expected and normalized(warm, entry) == row.expected and off_status == "disabled" and cold_status == "miss" and warm_status == "hit" and before == after and (before |> any .name.ends_with(".zxshprep"))
  let cache_mode = cache.metadata()?.mode.bit_and(0o7777)
  fp"{receipt}/result.json".write(json.encode({ok: ok and cache_mode == 0o700, off: off_status, cold: cold_status, unchanged: warm_status, cache_files: before.len(), unchanged_bytes: before == after, cache_mode: cache_mode})?)
  ok and cache_mode == 0o700
}

pure note_count(result: Ran) -> Int {
  (result.stdout + result.stderr).split("note[lint.prefer-text-pattern]").len() - 1
}

proc lint_one(row: LintRow, root: Path, receipt: Path, runner: Path, environment: Map[Str]) -> Result[LintArm] {
  root.mkdir()
  receipt.mkdir()
  let source = root / "case.xsh"
  source.write(row.source)
  must_hash(source, row.sha256)
  fp"{receipt}/source.xsh".write(source.read_bytes()?)
  let quiet = observe(runner, ["lint", source.display()], root, environment)?
  raw(receipt / "quiet", quiet)
  must_hash(source, row.sha256)
  let selected = observe(runner, ["lint", "--only", "lint.prefer-text-pattern", source.display()], root, environment)?
  raw(receipt / "selected", selected)
  must_hash(source, row.sha256)
  let fixed = observe(runner, ["lint", "--fix", "--only", "lint.prefer-text-pattern", source.display()], root, environment)?
  raw(receipt / "fix", fixed)
  let unchanged = hash.sha256(source)?.hex() == row.sha256
  fp"{receipt}/after-fix.xsh".write(source.read_bytes()?)
  {quiet: normalized(quiet, source), selected: normalized(selected, source), fixed: normalized(fixed, source), unchanged: unchanged}
}

proc lint_row(row: LintRow, work: Path, receipt: Path, rust: Path, zxsht: Path, rust_env: Map[Str], zig_env: Map[Str]) -> Result[LintResult] {
  assert rx"^[a-z][a-z0-9-]*$".matches(row.id)
  work.mkdir()
  receipt.mkdir()
  let a = lint_one(row, work / "rust", receipt / "rust", rust, rust_env)?
  let b = lint_one(row, work / "candidate", receipt / "candidate", zxsht, zig_env)?
  let na = note_count(a.selected)
  let nb = note_count(b.selected)
  let calibrated = (a.quiet.status == 0 or a.quiet.status == 1) and note_count(a.quiet) == 0 and a.selected.status == 0 and na == row.notes and (a.fixed.status == 0 or a.fixed.status == 1) and a.unchanged
  let unchanged = a.unchanged and b.unchanged
  let matched = (b.quiet.status == 0 or b.quiet.status == 1) and note_count(b.quiet) == 0 and b.selected == a.selected and nb == na and (b.fixed.status == 0 or b.fixed.status == 1) and unchanged
  fp"{receipt}/comparison.json".write(json.encode({id: row.id, disposition: row.disposition, calibrated: calibrated, matched: matched, rust_notes: na, candidate_notes: nb, unchanged: unchanged, rust: a, candidate: b})?)
  {id: row.id, disposition: row.disposition, calibrated: calibrated, matched: matched, rust_notes: na, candidate_notes: nb, unchanged: unchanged}
}

proc gate(candidate: Path, reference: Path, manifest_path: Path, fixture: Path, output: Path, revision: Str, tree: Str, products: Products, cache_only: Bool) {
  let candidate = candidate.resolve()?
  let reference = reference.resolve()?
  let zxsh = candidate / "zxsh"
  let zxsht = candidate / "zxsht"
  let helper = candidate / "xsh-test-helper"
  let rust = reference / "xsh"
  let xsht = reference / "xsht"
  let rust_helper = reference / "xsh-test-helper"
  must_hash(manifest_path, MANIFEST_SHA)
  let manifest = json.decode(manifest_path.read_text()?)?.require_exact(Manifest)?
  assert manifest.schema == 1 and manifest.text_source == TEXT_SOURCE and manifest.reference.revision == B293
  assert manifest.native_ids.len() == 13 and manifest.paired_ids.len() == 8 and manifest.units.len() == 15 and manifest.direct.len() == 54 and manifest.holds.len() == 2 and manifest.lint.len() == 8
  var positives = 0
  var negatives = 0
  for row in manifest.direct {
    if row.expected.status == 0 { positives += 1 }
    if row.expected.status == 2 { negatives += 1 }
  }
  assert positives == 21 and negatives == 33
  must_hash(zxsh, products.zxsh)
  must_hash(zxsht, products.zxsht)
  must_hash(helper, products.helper)
  must_hash(rust, manifest.reference.xsh)
  must_hash(xsht, manifest.reference.xsht)
  must_hash(rust_helper, manifest.reference.helper)
  must_hash(fixture, manifest.reference.fixture_sha256)
  assert applet.current_exe()?.resolve()? == rust, "run only with frozen Rust b293"
  let head = run.capture --text git rev-parse HEAD
  let git_tree = run.capture --text git rev-parse "HEAD^{tree}"
  let clean = run.capture --text git status --porcelain --untracked-files=all
  let machine = run.capture --text uname -sm
  let version = run.capture --text $zxsh --version
  assert head.status.ok and head.stdout.trim() == revision and git_tree.status.ok and git_tree.stdout.trim() == tree and clean.status.ok and clean.stdout == ""
  assert machine.status.ok and machine.stdout.trim() == "Linux x86_64" and version.status.ok and version.stdout.trim().ends_with(f" ({revision})")
  for binary in [zxsh, zxsht, helper, rust, xsht, rust_helper] {
    let header = elf.inspect(binary)?
    assert header.class == "ELF64" and header.endian == "little" and header.machine == "x86_64" and header.interpreter == "" and header.needed.is_empty()
  }
  assert ! output.exists(follow_symlinks: false)?
  let parent = fs.open_root(output.parent())?
  parent.mkdir(fp"{output.name()}".require()?, mode: 0o700)
  let output = output.resolve()?
  fp"{output}/manifest.json".write(manifest_path.read_bytes()?)
  fp"{output}/reference-string-patterns.xsh".write(fixture.read_bytes()?)
  fp"{output}/identity.json".write(json.encode({revision: revision, tree: tree, text_source: manifest.text_source, reference: manifest.reference, products: products, host: machine.stdout.trim(), version: version.stdout.trim()})?)
  let workdir = fs.tempdir_in(output.parent())?
  defer { workdir.close() }
  let work = workdir.host_path()?
  let rust_env = fresh_env(work / "rust-env", rust, xsht, rust_helper)?
  let zig_env = fresh_env(work / "zig-env", zxsh, zxsht, helper)?
  if cache_only {
    assert manifest.cache_row == "original-01"
    let selected = collect {
      for row in manifest.direct { if row.id == manifest.cache_row { yield row } }
    }
    assert selected.len() == 1 and selected[0].expected.status == 0
    let cache_ok = cache_replay(selected[0], work / "cache-work", output / "cache", rust, zxsh, rust_env, zig_env)?
    must_hash(zxsh, products.zxsh)
    must_hash(zxsht, products.zxsht)
    must_hash(helper, products.helper)
    must_hash(rust, manifest.reference.xsh)
    must_hash(xsht, manifest.reference.xsht)
    must_hash(rust_helper, manifest.reference.helper)
    must_hash(fixture, manifest.reference.fixture_sha256)
    must_hash(manifest_path, MANIFEST_SHA)
    let clean = run.capture --text git status --porcelain --untracked-files=all
    assert clean.status.ok and clean.stdout == ""
    fp"{output}/result.json".write(json.encode({source: revision, tree: tree, products: products, cache_only: true, cache_row: manifest.cache_row, cache_ok: cache_ok, original_native_repeated: false, direct_repeated: false, lint_repeated: false})?)
    assert cache_ok, "prepared cache subset failed; inspect raw receipts"
    return Ok()
  }
  let rust_native = native_suite(work / "rust-native", output / "rust-native", fixture, manifest.reference.fixture_sha256, manifest.native_ids, xsht, rust_env)?
  let zig_native = native_suite(work / "candidate-native", output / "candidate-native", fixture, manifest.reference.fixture_sha256, manifest.native_ids, zxsht, zig_env)?
  let native_ok = native_passed(rust_native, manifest.native_ids) and native_passed(zig_native, manifest.native_ids)
  fp"{output}/native.json".write(json.encode({rust: rust_native, candidate: zig_native, ok: native_ok})?)
  let direct = work / "direct"
  direct.mkdir()
  fp"{output}/direct".mkdir()
  let rows: List[Direct] = collect {
    for row in manifest.direct { yield direct_row(row, fp"{direct}/{row.id}", fp"{output}/direct/{row.id}", rust, zxsh, rust_env, zig_env)? }
  }
  let held: List[Direct] = collect {
    for row in manifest.holds { yield direct_row(row, fp"{direct}/{row.id}", fp"{output}/direct/{row.id}", rust, zxsh, rust_env, zig_env)? }
  }
  fp"{output}/direct.json".write(json.encode({required: rows, characterized_hold: held})?)
  let cache_row = collect {
    for row in manifest.direct { if row.id == manifest.cache_row { yield row } }
  }
  assert cache_row.len() == 1 and cache_row[0].expected.status == 0
  let cache_ok = cache_replay(cache_row[0], work / "cache-work", output / "cache", rust, zxsh, rust_env, zig_env)?
  fp"{output}/lint".mkdir()
  fp"{work}/lint".mkdir()
  let lint: List[LintResult] = collect {
    for row in manifest.lint { yield lint_row(row, fp"{work}/lint/{row.id}", fp"{output}/lint/{row.id}", xsht, zxsht, rust_env, zig_env)? }
  }
  fp"{output}/lint.json".write(json.encode(lint)?)
  must_hash(zxsh, products.zxsh)
  must_hash(zxsht, products.zxsht)
  must_hash(helper, products.helper)
  must_hash(rust, manifest.reference.xsh)
  must_hash(xsht, manifest.reference.xsht)
  must_hash(rust_helper, manifest.reference.helper)
  must_hash(fixture, manifest.reference.fixture_sha256)
  let direct_ok = rows |> all .calibrated and .matched
  let lint_required = collect {
    for row in lint { if row.disposition == "required" { yield row } }
  }
  let lint_ok = lint_required.len() == 5 and (lint_required |> all .calibrated and .matched and .unchanged)
  let hold_ok = (held |> all .calibrated) and (lint |> all .calibrated and .unchanged)
  fp"{output}/result.json".write(json.encode({source: revision, tree: tree, products: products, direct_count: rows.len(), direct_ok: direct_ok, cache_ok: cache_ok, native_original_ok: native_ok, lint_required_count: lint_required.len(), lint_ok: lint_ok, holds_recorded: hold_ok, native_original_ids: manifest.native_ids, paired_ids: manifest.paired_ids, unit_names: [unit.name for unit in manifest.units], qualification: "focused exact native/direct replay; paired and named product-unit gates must separately pass; mixed alternatives, additional diagnostic cascades and lint advisories/cap are explicit holds"})?)
  assert direct_ok and cache_ok and native_ok and lint_ok and hold_ok, "text pattern product replay held; inspect raw output; no retry or waiver"
  Ok()
}

cli main(candidate: Path, reference: Path, manifest: Path, fixture: Path, output: Path, revision: Str, tree: Str, zxsh_sha256: Str, zxsht_sha256: Str, helper_sha256: Str, cache_only: Bool = false) {
  gate(candidate, reference, manifest, fixture, output, revision, tree, {zxsh: zxsh_sha256, zxsht: zxsht_sha256, helper: helper_sha256}, cache_only)
}
