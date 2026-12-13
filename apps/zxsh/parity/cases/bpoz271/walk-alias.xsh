type Entries = List[FsEntry]
p"tree".mkdir()
let entries: Entries = fs.walk(p"tree", stat: false)? |> collect()
print ${entries.len()}
