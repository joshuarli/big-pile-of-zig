pure display(v:Union[Path,Int]) -> Str { match v { word is Path => word.display(), value is Int => f"{value}" } }
let rel:RelPath="a/b"
let choice:Union[RelPath,Int]=rel
let widened:Union[Path,Int]=choice
print ${display(widened)}
