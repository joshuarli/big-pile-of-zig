##! Optional postfix fixture.
let name: Str? = null
let label = if name == null { "default" } else { name.trim() }
print $label
