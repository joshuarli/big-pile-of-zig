error LocalError = Bad(message: Str)
var attempts = 0
proc tick() -> Result[Int] { attempts += 1; attempts }
let typed: Result[Int, LocalError] = Err(LocalError.Bad("typed"))
let joined = retry [0ms, 0ms] {
  let count = tick()?
  if count < 3 { let _ = typed? }
  count
}
print ${joined?} $attempts
let failing = retry [0ms] {
  assert tick()? == 0
  let _ = typed?
}
print ${failing is Err(_)} $attempts
