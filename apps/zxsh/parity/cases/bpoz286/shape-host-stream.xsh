p"d".mkdir()?
p"d/a".write("x")?
p"d/b".write("x")?
for item in fs.children(p"d")? |> enumerate() { print ${item.index} ${item.value.name} }
let dropped = fs.children(p"d")? |> drop(1)
print ${dropped.len()}
let z = fs.files(p"d") |> zip([1, 2, 3])
print ${z.len()}
let r = fs.children(p"d")? |> repeat(2)
print ${r.len()}
let b = fs.children(p"d")? |> batch(count: 1)
print ${b.len()}
