p"tree".mkdir()
let entries: List[FsEntry] = fs.walk(p"tree", stat: true)? |> collect()
print ${entries.len()}
