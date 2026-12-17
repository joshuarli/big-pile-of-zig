p"d".mkdir()?
p"d/a.txt".write("aa")?
p"d/b.txt".write("bb")?
p"d/c.txt".write("cc")?
p"d/sub".mkdir()?
p"d/sub/d.txt".write("dd")?
p"e".mkdir()?
p"e/only.txt".write("x")?

let limited = fs.files(p"e") |> take(1) |> map .name |> sort
print ${limited.join(",")}
let files_last = fs.files(p"e") |> last()?
print $files_last.name
let first = fs.children(p"d", ordered: true)? |> first()?
print $first.name
let last = fs.children(p"d", ordered: true)? |> last()?
print $last.name
let sorted = fs.files(p"d") |> sort-by .path |> map .name
print ${sorted.join(",")}
let walk_names = fs.walk(p"d") |> map .name |> sort
print ${walk_names.join(",")}
let walk_taken = fs.walk(p"d") |> take(1)
print $walk_taken.len()
