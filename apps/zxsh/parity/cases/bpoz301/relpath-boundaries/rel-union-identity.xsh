pure check(v:Union[Str,List[Path]]) -> Int {
  match v { text is Str => text.byte_len(), paths is List[Path] => paths.len() }
}
let rels:List[RelPath]=["x","y/z"]
let union:Union[Str,List[Path]]=rels
let copy=union
print ${check(copy)} ${rels.len()}
