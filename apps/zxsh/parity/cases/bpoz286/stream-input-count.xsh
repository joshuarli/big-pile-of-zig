p"d".mkdir()?
p"d/xx00".write("a")?
p"d/xx01".write("b")?
p"d/other".write("c")?
p"d/xxdir".mkdir()?
print ${fs.children(p"d")? |> count()}
assert (fs.children(p"d")? |> count()) == 4
print ${fs.files(p"d")? |> count()}
