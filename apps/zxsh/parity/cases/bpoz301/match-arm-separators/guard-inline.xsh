pure f(x:Int)->Int { match x { 1 => guard false else { return 7 } 2 => { return 2 } else => 3 } }
print f(1)
print f(2)
