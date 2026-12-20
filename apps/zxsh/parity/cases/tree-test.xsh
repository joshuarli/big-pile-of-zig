enum Tree {
  Leaf(Int),
  Branches(List[List[Tree]]),
}
pure count(node: Tree) -> Int {
  match node {
    Leaf(n) => n
    Branches(rows) => rows.len()
  }
}
let root = Branches([[Leaf(1)], [Branches([[Leaf(3)]])]])
assert count(root) == 2
print (count(Leaf(9)))
