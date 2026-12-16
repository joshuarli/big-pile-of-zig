##! Optional postfix refusal fixture.
let name: Str? = null
let label = if name == null { "default" } else { print "selected"; name.trim() }
var mutable: Str? = null
mutable = "x"
let renamed = if mutable == null { "default" } else { mutable.trim() }
let commented = if name == null {
  # retain explanation
  "default"
} else { name.trim() }
type Item = {name: Str?}
let item: Item? = null
let nested: Str? = if item == null { "default" } else { item.name }
print $label $renamed $commented ${nested ?? ""}
