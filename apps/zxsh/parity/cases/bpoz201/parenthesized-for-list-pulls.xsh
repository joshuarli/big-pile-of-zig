proc observed(x: Int) [] -> Int { print f"call:{x}"; x + 1 }
proc main() [] {
  for x in ([1, 2] |> map(observed)) { print $x; break }
}
