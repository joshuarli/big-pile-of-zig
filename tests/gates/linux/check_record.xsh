##! Validate one native Linux qualification results record and its exact revision.
##! This does not handle the distinct sharded record format.

use check_record_payload as payload

proc check_record(arguments: List[Str]) -> Result[Int, Error] {
  let program = process.script_path()?.display()
  if arguments.len() != 1 and arguments.len() != 2 {
    eprint f"usage: {program} RESULTS-DIR [EXPECTED-REVISION]"
    return Ok(2)
  }
  let expected = if arguments.len() == 2 { arguments[1] } else { e"EXPECTED_REVISION" ?? "" }
  if expected.is_empty() {
    eprint f"usage: {program} RESULTS-DIR EXPECTED-REVISION"
    eprint "or set EXPECTED_REVISION"
    return Ok(2)
  }
  let record = payload.child(payload.lexical_path(arguments[0]), "results.json")
  # pathlib.is_file follows the leaf symlink; Path.is_file deliberately
  # does not. Use the explicit following lookup and still refuse non-files.
  let kind = record.kind(follow_symlinks: true) ?? null
  let decision = if kind != "file" {
    payload.reject(f"missing {record}")
  } else {
    match record.read_text() {
      Ok(text) => payload.check_payload(text, record.display(), expected)
      Err(failure) => payload.reject(failure.message)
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
