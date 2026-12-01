pure read(value: Str?) -> Str {
  return "absent" when value == null
  let text: Str = value
  text
}
print ${read(null)} ${read("present")}
