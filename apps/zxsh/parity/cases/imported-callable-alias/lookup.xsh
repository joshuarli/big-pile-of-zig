use identity as models
const identity_name = "identity"
let by_field = models.identity
let by_get = models.get(identity_name)?
let by_index = models[identity_name]
let field_integer = by_field(value: 42)
let get_text = by_get("demo")
let index_boolean = by_index(false)
assert field_integer == 42
assert get_text == "demo"
assert !index_boolean
print $field_integer
print $get_text
print $index_boolean
