##! Variance exports.
## Takes an Int.
export pure take(s: Int) -> Int { s + 1 }
## Shows anything.
export pure show(s: Any) -> Str { "x" }
## Takes a list of Int.
export pure takes(xs: List[Int]) -> Int { xs[0] + 1 }
## Calls its callback with text.
export pure apply(f: pure(x: Any) -> Int) -> Int { f("text") }
## Returns Any.
export pure give() -> Any { "text" }
## A record of Int.
export type RI = {n: Int}
## Takes a record of Int.
export pure rec(r: RI) -> Int { r.n + 1 }
