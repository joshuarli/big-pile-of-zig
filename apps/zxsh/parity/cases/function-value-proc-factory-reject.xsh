var shared = {items: [0]}
proc remember(value) {
  shared.items = shared.items.push(value)
  value
}
proc factory() { return remember }
let captured = factory()?
let integer = captured(42)
let text = captured("demo")
