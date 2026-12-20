enum Tree {
  Leaf(Int),
  Group(List[List[Tree]]),
}
pure count(node: Tree) -> Int {
  match node {
    Leaf(n) => n
    Group(rows) => rows.len()
  }
}
let root = Group([[Leaf(1)], [Group([[Leaf(3)]])]])
assert count(root) == 2
print (count(Leaf(9)))
