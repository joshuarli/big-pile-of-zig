proc hold(value: Stream[Int]) [] -> Int { 1 }
let callable: Proc = hold
print "bound"
print (callable.call(1)?.require(Int)?)
