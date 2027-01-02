pure size(v:Union[Str,Map[Path]]) -> Int { match v { text is Str => text.byte_len(), paths is Map[Path] => paths.len() } }
let paths:Map[RelPath]={a:"x",b:"y/z"}
print ${size(paths)}
