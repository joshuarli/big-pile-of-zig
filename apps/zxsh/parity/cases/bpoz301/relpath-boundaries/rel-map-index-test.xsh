let paths:Map[Path]={a:p"a/b"}
if paths["a"] is RelPath { print ${paths["a"].parent()} }
