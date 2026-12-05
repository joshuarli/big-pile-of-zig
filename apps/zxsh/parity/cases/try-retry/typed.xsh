error LocalError = Bad(message: Str) | Worse(code: Int)
let bad: Result[Int, LocalError] = Err(LocalError.Worse(3))
let good: Result[Int, LocalError] = Ok(5)
let typed = try {
  let value = good?
  let other = bad?
  value + other
}
print ${typed is Err(LocalError.Worse)}
let kept: Result[Int, LocalError] = try { good? + 1 }
print ${kept?}
pure nested() -> Result[Result[Int]] { Ok(Ok(11)) }
print ${(nested()?)?}
let mixed = try {
  let value = good?
  let parsed = "z".parse_int()?
  value + parsed
}
print ${mixed is Err(_)}
