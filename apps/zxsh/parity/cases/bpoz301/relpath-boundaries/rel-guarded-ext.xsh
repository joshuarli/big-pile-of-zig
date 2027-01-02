let rel:RelPath?="a/b.txt"
let missing:RelPath?=null
print ${rel?.ext() ?? "none"} ${missing?.ext() ?? "none"}
