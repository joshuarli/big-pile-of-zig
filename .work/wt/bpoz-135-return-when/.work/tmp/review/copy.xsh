proc copy(value) [] {
  let copied = value
  copied
}
proc copy_integer(value: Int) [] -> Result[Int] {
  let copied = value
  copied
}
let inferred_integer = copy(42)?
let grounded_integer = copy_integer(42)?
let inferred_text = copy("demo")?
assert inferred_integer == 42
assert grounded_integer == 42
assert inferred_text == "demo"
print $inferred_integer
print $grounded_integer
print $inferred_text
