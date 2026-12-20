type Parsed = {code: List[Int], at: Int}
let start: Parsed = {code: [7], at: 4}
pure reset(state, cond: Bool) { if cond { {...state, code: ["x"]} } else { state } }
let cleared = reset(start, true)
