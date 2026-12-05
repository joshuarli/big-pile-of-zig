error Trouble = Bad(code: Int)
let r: Result[Bool, Str] = Ok(true)
let a = r and true
let b = true or r
let t: Trouble = Trouble.Bad(code: 1)
let c = t and true
