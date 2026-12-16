proc main() [error] {
  let normalized = json.decode(json.encode({name: "pkg"})?)?
  let values = [1, 2, 3] |> where true |> map .
  let _ = normalized
}
