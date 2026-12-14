error A = One(code: Int)
error B = Two(code: Int)
pure pick(flag) { if flag { return Err(A.One(code: 7)) } 
 Err(B.Two(code: 0)) }
print "x"
