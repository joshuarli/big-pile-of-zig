# Origin: Rust XSH 2c92eebef still rejects == between two optionals of
# different integer types and between an optional integer and a Float or Str.
let a: UInt? = 5
let b: Int? = 5
print (a == b)
print (a == 5.0)
print (a == "5")
