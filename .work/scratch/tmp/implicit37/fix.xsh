error ProofError = Usage(message: Str) | Failed(kind: Str, message: Str) | Missing(message: Str) : NotFound

error StageError = Skipped(message: Str) | Broken(detail: Str)

proc check(name: Str) -> Result[Unit, ProofError] {
  let message = f"no {name}"
  return Err(ProofError.Usage(message: "empty name")) when name == ""
  return Err(.Missing(message:)) when name == "gone"
  return Err(ProofError.Failed(kind: "kind", message:)) when name == "bad"
}

for name in ["", "gone", "bad", "ok"] {
  match check(name) {
    Err(ProofError.Usage {message}) => print f"usage: {message}"
    Err(ProofError.Missing {message: text}) => print f"missing: {text}"
    Err(error) => print $error.message
    Ok(_) => print "ok"
  }
}
print ${StageError.Skipped("positional already").message}
print ${StageError.Broken("detail").message}
