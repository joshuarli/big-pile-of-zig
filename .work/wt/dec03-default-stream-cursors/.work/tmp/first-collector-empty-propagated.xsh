stream empty(include: Bool = false) [io, error] -> Stream[Int] {
  defer { print "closed empty source" }
  if include { yield 9 }
}
print ${empty() |> first()?}
