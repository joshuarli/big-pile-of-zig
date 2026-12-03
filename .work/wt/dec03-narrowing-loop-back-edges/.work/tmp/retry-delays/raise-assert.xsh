let value: Result[Int] = retry [0ms] { assert false; 2 }
print (value ?? 7)
