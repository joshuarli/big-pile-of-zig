##! Validate exact native Linux shard, lane and execution coverage.
##! Structured receipts are the primary graph contract; keep the independent
##! legacy summary shadow until BPOZ-330 has qualified the migration.

use check_record_payload as payload

const expected_profiles = ["M0", "M1", "M2", "M3", "M4", "isolation", "offline-checkout", "offline-relocated", "tests-compress", "tests-network", "tests-system"]
const test_profiles = ["tests-compress", "tests-system", "tests-network"]
const fixed_steps = ["test-component", "test-xsh-contract", "fuzz-http"]
const step_pattern = rx"^(test-unit-[a-z0-9-]+|test-component|test-xsh-contract|fuzz-http) success$"
const run_pattern = rx"^[\s|]*\+\- run test(?:\s|$)"

type Step = {count: Int, nested: Bool, location: Str}
type Shard = {directory: Path, data: Map[Any], profiles: List[Any]}
type Declared = {directory: Path, data: Map[Any], profile: Map[Any], name: Str}

error GateError = Invalid

pure invalid(message: Str) -> GateError { .Invalid(message) }

pure text_field(data: Map[Any], key: Str) -> Str? {
  if let value is Str = data.get(key) ?? null {
    value
  } else {
    null
  }
}

pure int_field(data: Map[Any], key: Str) -> Int? {
  if let value is Int = data.get(key) ?? null {
    value
  } else {
    null
  }
}

pure increment(counts: Map[Int], key: Str) -> Map[Int] {
  counts.set(key, (counts.get(key) ?? 0) + 1)
}

pure difference(left: List[Str], right: List[Str]) -> List[Str] {
  [name for name in left if !(name in right)]
}

# pathlib's nonrecursive glob includes leading-dot entries. XSH's glob
# deliberately omits them unless the pattern names the dot.
proc children(directory: Path, pattern: Str, hidden: Str) -> Result[List[Path], Error] {
  var paths: Map[Path] = {}
  for path in directory.glob(pattern)? + directory.glob(hidden)? {
    paths = paths.set(path.display(), path)
  }
  Ok(paths.values())
}

proc read_object(path: Path) -> Result[Map[Any], Error] {
  let text = path.read_text()?
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(failure) => {
      let message = failure.message
      let duplicate = rx"^duplicate key `(.*)`$".captures(message)
      return Err(invalid(f"duplicate JSON key {duplicate[1]}")) when duplicate.len() > 1
      return Err(invalid(f"malformed JSON in {path}: {message}"))
    }
  }
  if let Ok(value) = decoded.require(Map[Any]) {
    Ok(value)
  } else {
    Err(invalid(f"malformed JSON object in {path}"))
  }
}

proc required_units() -> Result[List[Str], Error] {
  let repo = process.script_path()?.parent().parent().parent().parent()
  let registry = payload.child(repo, "tests/xsh-contract/registry.tsv")
  var modules: Map[Int] = {["stdx"]: 1}
  let rows = csv.read(registry, headers: false, delimiter: "\t")?.require(List[List[Str]])?
  for fields in rows {
    if fields.len() >= 7 and fields[5] == "behavior" and fields[6] == "required" and fields[2] != "-" {
      modules = modules.set(fields[2], 1)
    }
  }
  Ok([f"test-unit-{name}" for name in modules.keys()])
}

proc successful_steps(log: Path) -> Result[Map[Step], Error] {
  var results: Map[Step] = {}
  var current = ""
  for line in log.lines()? {
    let captures = step_pattern.captures(line)
    if captures.len() > 1 {
      current = captures[1]
      let previous = results.get(current) ?? Step(0, false, log.display())
      results = results.set(current, Step(previous.count + 1, previous.nested, previous.location))
    } else if !current.is_empty() and run_pattern.matches(line) {
      let previous = results.get(current)?
      results = results.set(current, Step(previous.count, true, previous.location))
    }
  }
  Ok(results)
}

pure validate_lane_counts(counts: Map[Int], units: List[Str]) -> Result[List[Str], Error] {
  for name in units {
    let count = counts.get(name) ?? 0
    if count != 1 { return Err(invalid(f"{name} succeeded {count} times across the shards, expected exactly once")) }
  }
  let actual = [name for name in counts.keys() if name.starts_with("test-unit-")]
  if actual != units {
    let missing = difference(units, actual).join(separator: ",")
    let extra = difference(actual, units).join(separator: ",")
    return Err(invalid(f"executed unit test steps do not match the required module set; missing={missing} extra={extra}"))
  }
  for name in fixed_steps {
    let count = counts.get(name) ?? 0
    if count != 1 { return Err(invalid(f"{name} succeeded {count} times across the shards, expected exactly once")) }
  }
  let expected = units + fixed_steps
  let extra = difference(counts.keys(), expected)
  if !extra.is_empty() { return Err(invalid(f"unexpected executed test lane: {extra.join(separator: ",")}")) }
  Ok(counts.keys())
}

proc validate_legacy(logs: List[Path], units: List[Str]) {
  var counts: Map[Int] = {}
  var merged: Map[Step] = {}
  for log in logs {
    let steps = successful_steps(log)?
    for {key: name, value: step} in steps {
      counts = counts.set(name, (counts.get(name) ?? 0) + step.count)
      let previous = merged.get(name) ?? Step(0, false, log.display())
      merged = merged.set(name, Step(previous.count + step.count, previous.nested or step.nested, previous.location))
    }
  }
  for name in validate_lane_counts(counts, units)? {
    let step = merged.get(name)?
    if !step.nested { return Err(invalid(f"{name} succeeded without a nested run test step in {step.location}")) }
  }
  Ok(())
}

proc validate_receipt(declared: Declared, log: Path) -> Result[List[Str], Error] {
  let name = declared.name
  let path = payload.child(declared.directory, f"execution/{name}.json")
  if (path.kind(follow_symlinks: true)? ?? "") != "file" { return Err(invalid(f"missing execution receipt {path}")) }
  let receipt = read_object(path)?
  if receipt.keys() != ["invocation", "lanes", "profile", "revision", "runs", "schema", "target"] {
    return Err(invalid(f"invalid execution receipt fields in {path}"))
  }
  let nonce = text_field(declared.profile, "receipt_invocation")
  if nonce == null or nonce == "" or text_field(receipt, "schema") != "bpoz.linux.test-execution.v1" or
    text_field(receipt, "revision") != text_field(declared.data, "revision") or
    text_field(receipt, "target") != text_field(declared.data, "target") or
    text_field(receipt, "profile") != name or text_field(receipt, "invocation") != nonce {
    return Err(invalid(f"execution receipt identity mismatch in {path}"))
  }
  let runs = if let Ok(value) = (receipt.get("runs") ?? null).require(List[Any]) {
    value
  } else {
    return Err(invalid(f"empty or malformed execution graph in {path}"))
  }
  let lanes = if let Ok(value) = (receipt.get("lanes") ?? null).require(List[Any]) {
    value
  } else {
    return Err(invalid(f"empty or malformed execution graph in {path}"))
  }
  if runs.is_empty() or lanes.is_empty() { return Err(invalid(f"empty or malformed execution graph in {path}")) }

  var kinds = []
  for row in runs {
    let entry = if let Ok(value) = row.require(Map[Any]) {
      value
    } else {
      return Err(invalid(f"unexecuted or malformed run in {path}"))
    }
    let kind = text_field(entry, "kind") ?? ""
    let cached = entry.get("cached") ?? null
    if entry.keys() != ["cached", "disposition", "id", "kind", "name"] or
      int_field(entry, "id") != kinds.len() or (text_field(entry, "name") ?? "").is_empty() or
      !(kind in ["test", "driver", "command"]) or text_field(entry, "disposition") != "accepted" or !(cached is false) {
      return Err(invalid(f"unexecuted or malformed run in {path}"))
    }
    kinds += [kind]
  }
  var lane_names: Map[Int] = {}
  var referenced: Map[Int] = {}
  for row in lanes {
    let lane = if let Ok(value) = row.require(Map[Any]) {
      value
    } else {
      return Err(invalid(f"malformed lane in {path}"))
    }
    let lane_name = text_field(lane, "name") ?? ""
    if lane.keys() != ["name", "runs"] or text_field(lane, "name") == null {
      return Err(invalid(f"malformed lane in {path}"))
    }
    let ids = if let Ok(value) = (lane.get("runs") ?? null).require(List[Any]) {
      value
    } else {
      return Err(invalid(f"duplicate or empty lane in {path}"))
    }
    if lane_name in lane_names.keys() or ids.is_empty() { return Err(invalid(f"duplicate or empty lane in {path}")) }
    var local_ids = []
    var has_test = false
    for raw_id in ids {
      let id = if let value is Int = raw_id {
        value
      } else {
        return Err(invalid(f"missing or duplicate run reference in {path}"))
      }
      if id < 0 or id >= kinds.len() or id in local_ids { return Err(invalid(f"missing or duplicate run reference in {path}")) }
      local_ids += [id]
      referenced = referenced.set(f"{id}", 1)
      if kinds[id] == "test" or (lane_name == "fuzz-http" and kinds[id] == "driver") { has_test = true }
    }
    return Err(invalid(f"lane lacks a test execution in {path}")) unless has_test
    lane_names = lane_names.set(lane_name, 1)
  }
  if referenced.keys().len() != kinds.len() { return Err(invalid(f"unreferenced run in {path}")) }

  if (log.kind(follow_symlinks: true)? ?? "") != "file" { return Err(invalid(f"missing test-lane log {log}")) }
  let legacy = successful_steps(log)?
  if legacy.keys() != lane_names.keys() { return Err(invalid(f"structured and legacy lane coverage disagree in {path}")) }
  for step in legacy.values() {
    guard step.count == 1 else { return Err(invalid(f"structured and legacy lane coverage disagree in {path}")) }
  }
  Ok(lane_names.keys())
}

proc validate_shard(path: Path, expected: Str, arch: Str, prefix: Str) -> Result[Shard, Error] {
  let directory = path.parent()
  let text = path.read_text()?
  let decision = payload.check_payload(text, path.display(), expected)
  return Err(invalid(decision.message)) when decision.code != 0
  let record = read_object(path)?
  let execution = text_field(record, "execution") ?? "None"
  if execution != "native" { return Err(invalid(f"{directory.name()}: expected native execution, got {execution}")) }
  let target = if let value is Str = record.get("target") ?? null {
    return Err(invalid(f"{directory.name()}: missing string field target in {path}")) when value.is_empty()
    value
  } else {
    return Err(invalid(f"{directory.name()}: missing string field target in {path}"))
  }
  if !prefix.is_empty() and !target.starts_with(prefix) {
    return Err(invalid(f"{directory.name()}: target is {target}, expected {prefix} for {arch}"))
  }
  let profiles = if let Ok(value) = (record.get("profiles") ?? null).require(List[Any]) {
    value
  } else {
    return Err(invalid(f"{directory.name()}: missing profiles list"))
  }
  let not_passed: List[Str] = collect {
    for raw_profile in profiles {
      let profile = if let Ok(value) = raw_profile.require(Map[Any]) {
        value
      } else {
        return Err(invalid(f"{directory.name()}: malformed profile record"))
      }
      let name = if let value is Str = profile.get("profile") ?? null {
        value
      } else {
        return Err(invalid(f"{directory.name()}: malformed profile record"))
      }
      yield name when text_field(profile, "status") != "pass"
    }
  }
  if !not_passed.is_empty() { return Err(invalid(f"{directory.name()}: profiles did not pass: {not_passed.join(separator: ",")}")) }
  Ok(Shard(directory:, data: record, profiles:))
}

proc check_sharded(root: Path, expected: Str, arch: Str) -> Result[Str, Error] {
  guard (root.kind(follow_symlinks: true)? ?? "") == "dir" else { return Err(invalid(f"missing shard results directory: {root}")) }
  let prefix = match arch {
    "" => ""
    "amd64" => "x86_64-linux"
    "arm64" => "aarch64-linux"
    else => { return Err(invalid(f"unknown QUALIFICATION_ARCH: {arch}")) }
  }
  let directories = children(root, "*", ".*")?
  var record_paths: Map[Path] = {}
  var actual_logs: Map[Int] = {}
  var actual_receipts: Map[Int] = {}
  for directory in directories {
    guard (directory.kind(follow_symlinks: true)? ?? "") == "dir" else { continue }
    for path in directory.glob("results.json")? { record_paths = record_paths.set(path.display(), path) }
    for path in payload.child(directory, "logs").glob("tests-*.log")? { actual_logs = actual_logs.set(path.display(), 1) }
    for path in children(payload.child(directory, "execution"), "*.json", ".*.json")? {
      actual_receipts = actual_receipts.set(path.display(), 1)
    }
  }
  if record_paths.keys().is_empty() { return Err(invalid(f"no shard results found under {root}")) }
  var profiles: Map[Int] = {}
  var logs: Map[Path] = {}
  var expected_receipts: Map[Int] = {}
  let declared: List[Declared] = collect {
    for path in record_paths.values() {
      let shard = validate_shard(path, expected, arch, prefix)?
      for raw_profile in shard.profiles {
        let profile = raw_profile.require(Map[Any])?
        let name = text_field(profile, "profile") ?? ""
        profiles = increment(profiles, name)
        if name in test_profiles {
          let log = payload.child(shard.directory, f"logs/{name}.log")
          let receipt = payload.child(shard.directory, f"execution/{name}.json")
          yield Declared(directory: shard.directory, data: shard.data, profile:, name:)
          logs = logs.set(log.display(), log)
          expected_receipts = expected_receipts.set(receipt.display(), 1)
        }
      }
    }
  }
  let duplicates = [name for name in profiles.keys() if (profiles.get(name) ?? 0) > 1]
  if !duplicates.is_empty() { return Err(invalid(f"profiles appear in more than one shard: {duplicates.join(separator: ",")}")) }
  if profiles.keys() != expected_profiles {
    let missing = difference(expected_profiles, profiles.keys()).join(separator: ",")
    let extra = difference(profiles.keys(), expected_profiles).join(separator: ",")
    return Err(invalid(f"sharded profiles do not match the required profile set; missing={missing} extra={extra}"))
  }
  if actual_logs.keys() != logs.keys() { return Err(invalid("undeclared or missing test-lane logs")) }
  if !difference(actual_receipts.keys(), expected_receipts.keys()).is_empty() { return Err(invalid("undeclared execution receipts")) }
  let units = required_units()?
  validate_legacy(logs.values(), units)
  var structured: Map[Int] = {}
  for entry in declared {
    let log = payload.child(entry.directory, f"logs/{entry.name}.log")
    for lane in validate_receipt(entry, log)? {
      structured = increment(structured, lane)
    }
  }
  let _ = validate_lane_counts(structured, units)?
  Ok(f"check-sharded-record: {record_paths.keys().len()} shards passed with every required profile and test lane exactly once")
}

proc run_sharded(arguments: List[Str]) -> Result[Int, Error] {
  let program = process.script_path()?.display()
  if arguments.len() != 1 and arguments.len() != 2 {
    eprint f"usage: {program} SHARD-RESULTS-DIR [EXPECTED-REVISION]"
    return Ok(2)
  }
  let expected = if arguments.len() == 2 { arguments[1] } else { e"EXPECTED_REVISION" ?? "" }
  if expected.is_empty() {
    eprint f"usage: {program} SHARD-RESULTS-DIR EXPECTED-REVISION"
    eprint "or set EXPECTED_REVISION"
    return Ok(2)
  }
  let arch = e"QUALIFICATION_ARCH" ?? ""
  match check_sharded(payload.lexical_path(arguments[0]), expected, arch) {
    Ok(message) => { print $message; Ok(0) }
    Err(failure) => { eprint f"check-sharded-record: {failure.message}"; Ok(1) }
  }
}

match run_sharded(args) {
  Ok(code) => { exit code }
  Err(failure) => { eprint f"check-sharded-record: {failure.message}"; exit 1 }
}
