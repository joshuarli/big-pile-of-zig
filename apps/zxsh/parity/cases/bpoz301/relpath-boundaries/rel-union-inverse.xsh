pure count(v:Union[Str,List[RelPath]]) -> Int { match v { text is Str => text.byte_len(), paths is List[RelPath] => paths.len() } }
let paths:List[Path]=[p"x",p"/etc"]
print ${count(paths)}
