pure size(v:Union[Str,List[Path]]) -> Int { match v { text is Str => text.byte_len(), paths is List[Path] => paths.len() } }
let rels:List[RelPath]=["x","y/z"]
let maybe:Union[Str,List[Path]]?=rels
print ${size(maybe ?? "none")}
