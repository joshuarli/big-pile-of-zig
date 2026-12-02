type Item = {name: Str}
pure linked(first, second, third, fourth) {
  var a = first; a = second
  var b = second; b = first; b = third
  var c = third; c = fourth
  var d = fourth; d = third
  {first, a, b, c, d}
}
pure relay(first, second, third, fourth) { linked(first, second, third, fourth) }
let result = relay(null, null, null, {name: "external"})
let original: Item? = result.first
assert original == null and result.a?.name == null and result.b?.name == null
assert result.c?.name == "external" and result.d?.name == null
