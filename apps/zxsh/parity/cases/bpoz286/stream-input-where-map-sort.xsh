p"d".mkdir()?
p"d/xx00".write("a")?
p"d/xx01".write("b")?
p"d/other".write("c")?
p"d/xxdir".mkdir()?
let names = fs.children(p"d")? |> where .name.starts_with("xx") |> map .name |> sort
print ${names.join(",")}
let sizes = fs.files(p"d")? |> map .size |> sort
print $sizes
