type Parsed = {code: List[Int], at: Int}
let start: Parsed = {code: [7], at: 4}
pure change(state) { {...state, code: ["x"]} }
let changed = change(start)
