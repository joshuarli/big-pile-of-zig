proc consume(entries: List[FsEntry]) { print ${entries.len()} }
p"tree".mkdir()
consume(fs.walk(p"tree", stat: false)? |> collect())
