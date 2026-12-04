var shared = {items: [0]}
type IntRemember = proc(value: Int) -> Result[Int]
proc remember(value: Int) -> Result[Int] {
  shared.items = shared.items.push(value)
  Ok(value)
}
proc factory() -> Result[IntRemember] { Ok(remember) }
let captured = factory()?
let integer = captured(42)?
print $integer
print $shared.items.len()
