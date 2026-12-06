error PredicateError = Missing : NotFound | Broken : InvalidData
proc load(flag: Bool) -> Result[Int, PredicateError] {
  if flag {
    return Err(.Broken("broken"))
  }
  Err(.Missing("missing"))
}
let missing: PredicateError = .Missing("missing")
let failure = Err(missing)
print "${failure is Err(is NotFound)} ${failure is Err(is InvalidData)}"
let a = load(true)
let b = load(false)
print "${a is Err(is NotFound)} ${a is Err(is InvalidData)} ${b is Err(is NotFound)} ${b is Err(is InvalidData)}"
let c: Result[Int, PredicateError] = Ok(1)
print "${c is Err(is NotFound)}"
