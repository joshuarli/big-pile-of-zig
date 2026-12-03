pure names(groups: List[List[Path]]) -> Str { groups[0][0].display() }
pure read_relative(groups: List[List[RelPath]]) -> Str { names(groups) }
let path: RelPath = p"doc"
assert read_relative([[path]]) == "doc"
