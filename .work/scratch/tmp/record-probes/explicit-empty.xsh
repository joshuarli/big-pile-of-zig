type Parsed = {code: List[Int], at: Int}
pure same(value) { value }
let start: Parsed = {code: [7], at: 4}
pure reset(state: Parsed, cond: Bool) { if cond { same({...state, code: []}) } else { state } }
let cleared = reset(start, true)
