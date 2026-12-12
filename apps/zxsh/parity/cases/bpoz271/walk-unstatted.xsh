p"tree".mkdir()
p"tree/file".write("a")
let entries: List[FsEntry] = fs.walk(p"tree", stat: false)? |> collect()
print ${entries.len()}
