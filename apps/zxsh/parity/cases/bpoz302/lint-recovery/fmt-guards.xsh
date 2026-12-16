##! Guarded postfix formatting fixture.
let text: Str? = null
let prefix = text?[..2] ?? "α"
let suffix = text?[1..] ?? "β"
let whole = text?[..] ?? "γ"
let values: List[Int]? = null
let item = values?[0] ?? 3
print (text?.trim() ?? prefix) $suffix $whole $item
