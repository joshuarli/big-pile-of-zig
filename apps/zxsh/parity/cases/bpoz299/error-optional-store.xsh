type Outcome = {name_failure: Error?, size: Int}

proc probe(target: Path) [fs] -> Outcome {
  match target.metadata() {
    Ok(entry) => return {name_failure: null, size: entry.size}
    Err(failure) => return {name_failure: failure, size: 0}
  }
}

proc first_failure(paths: List[Path]) [fs] -> Error? {
  var failure: Error? = null
  for candidate in paths {
    match candidate.metadata() {
      Ok(_) => continue
      Err(read_failure) => {
        failure = read_failure
        break
      }
    }
  }
  failure
}

let outcome = probe(p"/nonexistent-bpoz299")
print (outcome.size)
if let found = outcome.name_failure { print (found.message) } else { print "none" }
let missing = first_failure([p"/", p"/nonexistent-bpoz299/child"])
if let found = missing { print (found.message) } else { print "none" }
let present = first_failure([p"/"])
if let found = present { print (found.message) } else { print "none" }
