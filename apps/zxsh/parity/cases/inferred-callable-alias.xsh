let suffix = "!"
pure finish(value) {
  let captured = suffix
  value
}
let formatter = finish
let another = formatter
let text = another(value: "done")
let number = formatter(7)
assert text == "done"
assert number == 7
pure head(prefix, ...items: List[Int]) { prefix }
let head_alias = head
assert head_alias(false, @[3]) == false
proc log(value) {
  print $value
  value
}
let reporter = log
assert reporter("reported")? == "reported"
pure original() -> Int { 2 }
pure shadowed() -> Int { 1 }
pure call_local() -> Int { let shadowed = original; shadowed() }
assert call_local() == 2
print $text
print $number
