##! Removed record require migration fixture.
## A name.
export type Name = {name: Str}
const required = {name: "Str"}
let value = {name: "café", extra: 7}.require(Name)?
print $value.name
print $required.name
