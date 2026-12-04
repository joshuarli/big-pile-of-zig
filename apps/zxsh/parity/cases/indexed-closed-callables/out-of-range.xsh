type Callback = proc(value: Int) [io] -> Int
proc first(value: Int) [io] -> Int { print "called"; value }
proc argument() [io] -> Int { print "argument"; 1 }
let callbacks: List[Callback] = [first]
let index = 4
print ${callbacks[index](argument())}
