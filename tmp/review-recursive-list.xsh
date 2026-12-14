stream leaf() -> Stream[Int] { yield 1 }
stream forward(children: List[Stream[Int]], n: Int) [error] -> Stream[Int] {
  if n > 0 { yield @forward(children, n - 1) }
  yield @children[0]
}
proc main() [error] {
  let children = [leaf()]
  for x in forward(children, 2) { print $x }
}
