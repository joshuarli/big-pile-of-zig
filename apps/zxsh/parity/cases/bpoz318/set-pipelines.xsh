proc main() {
  let words = set.from(["pear", "apple", "fig"])
  let up = words |> map .upper()
  assert up == ["APPLE", "FIG", "PEAR"]
  let lengths = words |> map .byte_len()
  assert lengths == [5, 3, 4]
  let any = words |> any .byte_len() > 2
  let all = words |> all .byte_len() > 0
  assert any and all
  let filtered = words |> where .byte_len() > 3
  assert filtered == ["apple", "pear"]
  let total = set.from([1, 2, 3]) |> sum()
  assert total == 6
  let sorted = words |> sort
  assert sorted == ["apple", "fig", "pear"]
  assert (set.from([3, 1, 2]) |> min()) == Ok(1)
  assert (set.from([3, 1, 2]) |> max()) == Ok(3)
  assert (words |> first()) == Ok("apple")
  let collected = words |> map .upper() |> collect()
  assert collected == ["APPLE", "FIG", "PEAR"]
  print "ok"
}
