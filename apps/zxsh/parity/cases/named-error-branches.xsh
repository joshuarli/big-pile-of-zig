error Failure = Lost(message: Str)
pure forward(flag, value: Int) {
  if flag { Ok(value) } else { Err(Failure.Lost("forward")) }
}
let first: Result[Int] = forward(false, 7)
let second: Result[Int] = forward(true, 9)
assert second == Ok(9)
match first { Ok(value) => { print $value }
  Err(error) => { print $error.message } }
pure reverse(flag, value: Int) {
  if flag { Err(Failure.Lost("reverse")) } else { Ok(value) }
}
let reversed: Result[Int] = reverse(true, 9)
assert reversed is Err(Failure.Lost)
match reversed { Ok(value) => { print $value }
  Err(error) => { print $error.message } }
error Missing = Entry
let missed: Result[Int] = Err(Missing.Entry())
assert missed is Err(Missing.Entry)
match missed { Ok(value) => { print $value }
  Err(error) => { print $error.message } }
