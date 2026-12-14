let c = "1" + (["0"] |> repeat(2)).join("")
print $c
let xs = [1, 2]
let n = 1 + (xs |> enumerate).len()
print $n
