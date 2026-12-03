error Failure = Raised
pure code(value) { value.errno ?? 0 }
pure relay(value) { code(value) }
pure message(value) { value.message }
pure preserve(value) { let _ = value.message; value }
assert code(Failure.Raised("retained")) == 0
let present: Int? = 7
assert code({errno: present}) == 7
assert relay(Failure.Raised("retained")) == 0
let another: Int? = 11
assert relay({errno: another, message: "extra"}) == 11
let opaque: Any = 13
let selected: Any = message({message: opaque})
assert selected == 13
let retained: Failure = preserve(Failure.Raised("nominal"))
assert retained.message == "nominal"
print "field domains preserved"
