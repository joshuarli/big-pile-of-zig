let xs = ["a","b","c"]
print ${xs |> take(xs.len() - 1).join(".")}
let name = "[abc]".split("")
  |> drop(1)
  |> take(3).join("")
print $name
print ${xs |> take(2).len() + 1}
let s = xs |> take(1)[0]
print $s
