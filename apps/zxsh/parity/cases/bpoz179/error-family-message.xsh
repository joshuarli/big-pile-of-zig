error CountError = Invalid(count: UInt) | Other(reason: Str)
let r: Result[Unit, CountError] = Err(CountError.Other("why"))
match r {
  Err(e) => print $e.message
  Ok(_) => print ok
}
let s: Result[Unit, CountError] = Err(CountError.Invalid(3))
match s {
  Err(e) => print $e.message
  Ok(_) => print ok
}
error Single = Only(count: Int)
let u: Result[Unit, Single] = Err(Single.Only(1))
match u {
  Err(e) => print $e.message
  Ok(_) => print ok
}
error Coded = Only(message: Int)
let w: Result[Unit, Coded] = Err(Coded.Only(message: 4))
match w {
  Err(e) => print $e.message
  Ok(_) => print ok
}
