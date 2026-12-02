proc main(one: Path = p"default") [io] { print one.display() }
let words: List[Union[Str, Path]] = [p"literal path"]
main(@words)
