type Item = {name: Str}
pure known(value: Item?) -> Bool { value != null }
pure selected(value, gate) { if gate != null { known(value) } else { false } }
let gate: Int? = 1
let _ = selected({name: 7}, gate)
