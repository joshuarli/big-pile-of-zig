let value = retry [0ms] { 1 / 0 }
print (value ?? 7)
