proc bump(value: Int) [io] -> Int {
  print f"bump {value}"
  value + 1
}
proc greet(name: Str) -> Result[Str] { Ok(f"hello {name}") }
proc run_both() -> Result[Int] {
  let local: Proc = bump
  let first = local.call(10)?.require(Int)?
  Ok(first * 2)
}
let callable: Proc = bump
print (callable.call(1)?.require(Int)?)
let greeter: Proc = greet
print (greeter.call("xsh")?.require(Str)?)
print (run_both()?)
let wrong = greeter.call(3)
print (wrong is Err(_))
