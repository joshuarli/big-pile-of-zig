##! Validate a legacy Linux qualification results record.
##! This does not handle the distinct sharded record format.

type Decision = {code: Int, message: Str}

pure reject(message: Str) -> Decision {
  Decision(code: 1, message: f"check-record: {message}")
}

pure check_payload(text: Str, record: Str, expected: Str) -> Decision {
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(failure) => { return reject(f"malformed JSON in {record}: {failure.message}") }
  }
  let data = match decoded.require(Map[Any]) {
    Ok(value) => value
    Err(_) => { return reject(f"malformed JSON object in {record}") }
  }
  let revision = match data.get("revision") ?? null {
    value is Str => {
      if value.is_empty() { return reject(f"missing string field revision in {record}") }
      value
    }
    else => { return reject(f"missing string field revision in {record}") }
  }
  let compiler = match data.get("compiler") ?? null {
    value is Str => {
      if value.is_empty() { return reject(f"missing string field compiler in {record}") }
      value
    }
    else => { return reject(f"missing string field compiler in {record}") }
  }
  let counts = match (data.get("counts") ?? null).require(Map[Any]) {
    Ok(value) => value
    Err(_) => { return reject(f"missing counts object in {record}") }
  }
  let native = match counts.get("native") ?? null {
    value is Int => value
    else => { return reject(f"malformed execution counts in {record}") }
  }
  let emulated = match counts.get("emulated") ?? null {
    value is Int => value
    else => { return reject(f"malformed execution counts in {record}") }
  }
  # The producer counts profile rows: both counts must be nonnegative and
  # their sum must fit the same signed Int domain as the decoded fields.
  if native < 0 or emulated < 0 {
    return reject(f"negative execution counts in {record}")
  }
  if native > 9223372036854775807 - emulated {
    return reject(f"execution count sum exceeds signed 64-bit range in {record}")
  }
  if revision != expected { return reject(f"revision {revision} is not {expected}") }
  if compiler != "0.17.1" { return reject(f"compiler {compiler} is not the pinned 0.17.1") }
  let executed = native + emulated
  if executed <= 0 { return reject("no native or emulated profile executed") }
  Decision(code: 0, message: f"check-record: {revision} with compiler {compiler}, {executed} executed profile(s)")
}

# Match pathlib's lexical join: discard empty/dot parts, keep dot-dot and
# a double leading POSIX slash. Do not resolve symlinks or parent segments.
pure record_path(directory: Str) -> Path {
  let prefix = if directory.starts_with("//") and !directory.starts_with("///") { "//" } else {
    if directory.starts_with("/") { "/" } else { "" }
  }
  let parts = [part for part in directory.split("/") if !part.is_empty() and part != "."]
  Path(prefix + (parts + ["results.json"]).join(separator: "/"))
}

proc check_record(arguments: List[Str]) -> Result[Int, Error] {
  let program = process.script_path()?.display()
  if arguments.len() != 1 and arguments.len() != 2 {
    eprint f"usage: {program} RESULTS-DIR [EXPECTED-REVISION]"
    return Ok(2)
  }
  let expected = if arguments.len() == 2 { arguments[1] } else { env.get("EXPECTED_REVISION") ?? "" }
  if expected.is_empty() {
    eprint f"usage: {program} RESULTS-DIR EXPECTED-REVISION"
    eprint "or set EXPECTED_REVISION"
    return Ok(2)
  }
  let record = record_path(arguments[0])
  # pathlib.is_file follows the leaf symlink; Path.is_file deliberately
  # does not. Use the explicit following lookup and still refuse non-files.
  let kind = record.kind(follow_symlinks: true) ?? null
  let decision = if kind != "file" {
    reject(f"missing {record}")
  } else {
    match record.read_text() {
      Ok(text) => check_payload(text, record.display(), expected)
      Err(failure) => reject(failure.message)
    }
  }
  if decision.code == 0 { print $decision.message } else { eprint $decision.message }
  Ok(decision.code)
}

match check_record(args) {
  Ok(code) => { exit code }
  Err(failure) => {
    eprint f"check-record: {failure.message}"
    exit 1
  }
}
