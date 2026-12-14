type P = {n: Int, s: Str}
pure k(p: P) -> Str { p.s }
pure m(p: P, d: Int) -> Int { p.n % d }
let ps = [P(n: 1, s: "b"), P(n: 2, s: "a"), P(n: 3, s: "b")]
assert ("-12".split("") |> drop(1).join("")) == "12"
assert ([1, 2, 3, 4] |> drop(2).len()) == 2
let groups = ps |> group-by k(.) |> sort-by .key
assert groups[0].key == "a"
let parity = ps |> group-by m(., 2) |> sort-by .key
assert parity[0].key == 0
assert (ps |> unique-by k(.)).len() == 2
let offset = -("12" as Int)
assert offset == -12
assert " 0x1_0" as Int == 16
assert "9" as UInt == 9
