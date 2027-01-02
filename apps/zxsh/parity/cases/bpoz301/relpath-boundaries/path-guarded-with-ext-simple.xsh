let rel:Path?=p"a/b.txt"
let missing:Path?=null
let a=rel?.with_ext("x")
let b=missing?.with_ext("x")
print ${(a ?? p"none").display()} ${(b ?? p"none").display()}
