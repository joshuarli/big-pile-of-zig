proc main() [error] {
  let a: Record = if true { {A: "a"} } else { {A: "a", B: "b"} }
  let b: Record = if false { {A: "a"} } else { {A: "a", B: "b"} }
  let nested: Record = if a.get("A")?.require(Str)? == "a" { {X: "x"} } else if b.get("B")?.require(Str)? == "b" { {X: "x", Y: "y"} } else { {} }
  let av = a.get("A")?.require(Str)?
  let bv = b.get("B")?.require(Str)?
  let xv = nested.get("X")?.require(Str)?
  print f"{av} {bv} {xv}"
}
