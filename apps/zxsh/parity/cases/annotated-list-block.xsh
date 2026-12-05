let values: List[Int?] = { [86549, null] }
assert values[0] == 86549
assert values[1] == null
let total = 3
let computed: List[Int?] = {
  let extra = total + 1
  [extra, null]
}
let text: Str? = { null }
let nested: List[Int?] = { { [null, 4] } }
let empty: List[Str] = { [] }
print ${computed.len()} ${empty.len()}
assert computed[0] == 4
assert nested[1] == 4
assert text == null
pure size_of(items: List[Int?]) -> Int { items.len() }
assert size_of({ [null, 7] }) == 2
