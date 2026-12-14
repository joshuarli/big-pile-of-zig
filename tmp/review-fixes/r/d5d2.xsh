error A = One()
error B = Two()
pure pick(flag) { if flag { Err(A.One()) } else { Err(B.Two()) } }
print "x"
print ${pick(true) is Err(_)}
