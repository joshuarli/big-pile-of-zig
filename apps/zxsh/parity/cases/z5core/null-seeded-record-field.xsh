type A = {name: Str?, n: Int}
proc f(flag: Bool) -> Result[A] {
  var name = null
  loop {
    if flag { return Ok({name: name, n: 1}) }
    name = "x"
    return Ok({name: name, n: 2})
  }
}
print (f(true)?.n)
print (f(false)?.name ?? "none")
