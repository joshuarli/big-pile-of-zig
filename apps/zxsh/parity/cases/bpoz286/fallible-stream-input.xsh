p"d".mkdir()?
p"d/xx00".write("a")?
p"d/xx01".write("b")?
p"d/.hidden".write("c")?
p"d/xxdir".mkdir()?
print ${fs.files(p"d") |> count()}
print ${fs.children(p"d") |> count()}
print ${fs.walk(p"d") |> count()}
let names = fs.children(p"d") |> map .name |> sort
print ${names.join(",")}
proc f() [fs] -> Int {
  return fs.files(p"d") |> where .name.starts_with("xx") |> count()
}
print ${f()}
