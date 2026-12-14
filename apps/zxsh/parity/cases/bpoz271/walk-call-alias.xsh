type Entries = List[FsEntry]
proc consume(entries: Entries) { print ${entries.len()} }
p"alias-tree".mkdir()
consume(fs.walk(p"alias-tree", stat: false)? |> collect())
