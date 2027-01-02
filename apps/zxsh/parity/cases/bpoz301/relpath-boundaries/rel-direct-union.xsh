pure display(v:Union[Path,Int]) -> Str { match v { path is Path => path.display(), number is Int => f"{number}" } }
let rel:RelPath="a/b"
print ${display(rel)}
