type Narrow = {paths:List[RelPath]}
type Wide = {paths:List[Path]}
proc mutate(v:Union[Str,Wide]) -> List[Path] {
  match v { text is Str => [], row is Wide => { var copy=row.paths; copy += [p"/outside"]; copy } }
}
let src:Narrow={paths:["a","b"]}
let wide:Wide=src
let changed=mutate(wide)
print ${changed.len()} ${changed[2]} ${src.paths.len()} ${src.paths[1]}
