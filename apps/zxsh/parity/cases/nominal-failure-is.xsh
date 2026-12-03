error Trouble = Bad(message: Str) | Worse(message: Str)
error Other = Bad(message: Str)
proc fail_with(n: Int) [error] -> Result[Int] {
  return Err(Trouble.Bad("bad")) when n == 0
  return Err(Trouble.Worse("worse")) when n == 1
  return Err(Other.Bad("other")) when n == 2
  Ok(n)
}
for n in [0, 1, 2] {
  if let Err(failure) = fail_with(n) {
    assert failure is Trouble.Bad == (n == 0)
    assert failure is Trouble.Worse == (n == 1)
    assert failure is Other.Bad == (n == 2)
  } else { assert false }
}
