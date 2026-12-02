var captured = [1]
proc remember(value) {
  captured = captured.push(value)
  value
}
let integer = remember(42)?
let text = remember("demo")?
