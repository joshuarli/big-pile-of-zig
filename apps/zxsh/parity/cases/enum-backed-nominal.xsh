enum State: Str { Ready = "ok", Empty = "" }
pure same(value, state: State) { if state == .Ready { value } else { value } }
pure shadow(value, Ready: State) { {value, yes: Ready == .Ready} }
assert same(2, Ready) == 2
assert same("x", Empty) == "x"
assert shadow(2, Empty) == {value: 2, yes: false}
assert shadow("x", Ready) == {value: "x", yes: true}
