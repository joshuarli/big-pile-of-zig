error A = One()
error B = Two()
pure pick(flag) { return Err(A.One()) when flag
 Err(B.Two()) }
print "x"
print ${pick(true) is Err(_)}
