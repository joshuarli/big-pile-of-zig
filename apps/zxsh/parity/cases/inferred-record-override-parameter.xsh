type Parsed = {code: List[Int], at: Int}
pure same(value) { value }
let start: Parsed = {code: [7], at: 4}
pure reset(state, code) { same({...state, code: code}) }
let cleared = reset(start, [1])
