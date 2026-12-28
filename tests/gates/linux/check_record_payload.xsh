##! Shared strict validation for Linux qualification result payloads.

## A validated decision with its exit status and diagnostic.
export type Decision = {code: Int, message: Str}

## Construct a single-record validation failure.
export pure reject(message: Str) -> Decision {
  Decision(1, f"check-record: {message}")
}

## Validate the decoded result payload and pinned compiler/revision.
export pure check_payload(text: Str, record: Str, expected: Str) -> Decision {
  let decoded = match json.decode(text) {
    Ok(value) => value
    Err(failure) => { return reject(f"malformed JSON in {record}: {failure.message}") }
  }
  let data = if let Ok(value) = decoded.require(Map[Any]) {
    value
  } else {
    return reject(f"malformed JSON object in {record}")
  }
  let revision = if let value is Str = data.get("revision") ?? null {
    return reject(f"missing string field revision in {record}") when value.is_empty()
    value
  } else {
    return reject(f"missing string field revision in {record}")
  }
  let compiler = if let value is Str = data.get("compiler") ?? null {
    return reject(f"missing string field compiler in {record}") when value.is_empty()
    value
  } else {
    return reject(f"missing string field compiler in {record}")
  }
  let counts = if let Ok(value) = (data.get("counts") ?? null).require(Map[Any]) {
    value
  } else {
    return reject(f"missing counts object in {record}")
  }
  let native = if let value is Int = counts.get("native") ?? null {
    value
  } else {
    return reject(f"malformed execution counts in {record}")
  }
  let emulated = if let value is Int = counts.get("emulated") ?? null {
    value
  } else {
    return reject(f"malformed execution counts in {record}")
  }
  # The producer counts profile rows: both counts must be nonnegative and
  # their sum must fit the same signed Int domain as the decoded fields.
  return reject(f"negative execution counts in {record}") when native < 0 or emulated < 0
  if native > 9223372036854775807 - emulated {
    return reject(f"execution count sum exceeds signed 64-bit range in {record}")
  }
  return reject(f"revision {revision} is not {expected}") when revision != expected
  return reject(f"compiler {compiler} is not the pinned 0.17.1") when compiler != "0.17.1"
  let executed = native + emulated
  return reject("no native or emulated profile executed") when executed <= 0
  Decision(0, f"check-record: {revision} with compiler {compiler}, {executed} executed profile(s)")
}

## Match pathlib's lexical normalization without resolving links or parents.
export pure lexical_path(directory: Str) -> Path {
  let prefix = if directory.starts_with("//") and !directory.starts_with("///") { "//" } else {
    if directory.starts_with("/") { "/" } else { "" }
  }
  let parts = [part for part in directory.split("/") if !part.is_empty() and part != "."]
  let joined = prefix + parts.join(separator: "/")
  fp"{if joined.is_empty() { "." } else { joined }}"
}

## Join a known relative child to an already lexical-normalized directory.
export pure child(directory: Path, name: Str) -> Path {
  let base = directory.display()
  if base.is_empty() or base == "." { fp"{name}" } else {
    fp"{if base.ends_with("/") { base + name } else { base + "/" + name }}"
  }
}
