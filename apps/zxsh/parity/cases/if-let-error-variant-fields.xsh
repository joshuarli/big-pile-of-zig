error Trouble = Missing(path: Str) | Failed(code: Int, stage: Str)

proc inspect(result: Result[Int, Trouble]) {
  if let Err(.Failed {code: status, stage: location}) = result {
    print f"{location} {status}"
  } else {
    print "other"
  }
}

let failed: Result[Int, Trouble] = Err(Trouble.Failed(7, "read"))
let missing: Result[Int, Trouble] = Err(Trouble.Missing("name"))
let ok: Result[Int, Trouble] = Ok(9)
inspect(failed)
inspect(missing)
inspect(ok)
