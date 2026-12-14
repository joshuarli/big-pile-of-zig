use kinds as k
pure f(x: k.Kind) -> Int { match x { k.Tree(n) => n, k.File => 0 } }
print ${f(k.Tree(4))}
