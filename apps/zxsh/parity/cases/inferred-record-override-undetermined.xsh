type Parsed = {code: List[Int], at: Int}
pure same(value) { value }
let start: Parsed = {code: [7], at: 4}
pure reset(state) { same({...state, code: []}) }
let cleared = reset(start)
assert reset(start).code.len() == 0
