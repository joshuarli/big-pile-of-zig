for _ in range(2) {
  assert rx"^<([0-9]+)>".captures("<13>") == ["<13>", "13"]
  assert rx"^<([0-9]+)>".find("<13>")[0].end == 4
  assert rx"^([A-Z][a-z]+) ".captures("flood: hello").is_empty()
  assert rx"^([a-z]+):".captures("flood: hello")[1] == "flood"
  assert rx"[\x00-\x1f]".find("a\nb\t").len() == 2
}
assert rx"^([0-9]+)$".find("42")[0].end == 2
assert rx"^<([0-9]+)>".find("<7>")[0].end == 3
