p"d".mkdir()?
p"d/xx00".write("a")?
p"d/xx01".write("b")?
p"d/other".write("c")?
p"d/xxdir".mkdir()?
let made = fs.children(p"d")? |> where { |e| e.name.starts_with("xx") } |> count()
print $made
let dirs = fs.children(p"d")? |> where { |entry| entry.path.is_dir()? } |> count()
print $dirs
