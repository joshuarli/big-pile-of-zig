print "must not execute"
pure unused() -> Regex { rx"(" }
if false { let _ = rx"""[""" }
let a = rx"a{2,1}"
let b = rx"(?z)x"
let c = rx"\pL"
let d = rx"(?=a)"
let e = rx"""x)"""
