type P = {n: Int, s: Str}
pure k(p: P) -> Str { p.s }
let ps = [P(n: 1, s: "b"), P(n: 2, s: "a"), P(n: 3, s: "b")]
let g = ps |> group-by .s |> sort-by .key; print $g[0].key
