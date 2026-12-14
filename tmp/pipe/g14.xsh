type P = {n: Int, s: Str}
pure k(p: P) -> Str { p.s }
pure m(p: P, d: Int) -> Int { p.n % d }
let ps = [P(n: 1, s: "b"), P(n: 2, s: "a"), P(n: 3, s: "b")]
let u = ps |> unique-by k(.); print $u.len()
