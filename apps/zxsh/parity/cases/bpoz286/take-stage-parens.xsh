let xs = ["a","b","c"]
assert (xs |> take(2)) == ["a", "b"]
let n = !(xs |> take(2)).is_empty()
print $n
let m = 1 + (xs |> take(2)).len()
print $m
let q = true and (xs |> take(2)).is_empty()
print $q
