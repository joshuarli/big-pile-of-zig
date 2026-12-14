error A = One()
error B = Two()
pure pick(flag) { return Err(A.One()) when flag
 7 }
pure pick2(flag) { return Err(B.Two()) when flag
 7 }
print ${pick(true) is Err(_)}
