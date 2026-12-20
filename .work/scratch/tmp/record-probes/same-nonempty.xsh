type Parsed = {code: List[Int], at: Int}
pure same(value) { value }
let start: Parsed = {code: [7], at: 4}
pure reset(state, cond: Bool) { if cond { same({...state, code: [8]}) } else { state } }
let cleared = reset(start, true)
