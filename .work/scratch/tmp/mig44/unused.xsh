## A name.
export type Name = {name: Str}
type Age = {age: Int}
let value = {age: 42, name: "hi"}.require(Age)?
print $value.age
