type R={n:Int}
pure f(x:Int)->R { match x { 1 => {n:1}, else => {n:2} } }
print ${f(1).n}
