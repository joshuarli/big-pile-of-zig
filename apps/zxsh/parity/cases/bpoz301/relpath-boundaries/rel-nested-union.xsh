type Narrow = {paths:List[RelPath]}
type Wide = {paths:List[Path]}
pure size(v:Union[Str,Wide])->Int { match v { text is Str => text.byte_len(), row is Wide => row.paths.len() } }
let narrow:Narrow={paths:["a","b/c"]}
print ${size(narrow)}
