let t = "-12"
let s = t.split("") |> drop(1).join("")
print $s
let n = [1, 2, 3, 4] |> drop(2).len()
print $n
let z = [1, 2] |> zip(["a", "b"]).len()
print $z
let e = [1] |> drop(5).is_empty()
print $e
