var pulls = 0
var closed = 0
var settings = ""
stream source(value) { defer { closed += 1 }; pulls += 1; yield value; pulls += 1; yield value }
proc setting(label: Str, value: Int) -> Int { settings += label; value }
proc main() {
  let repeated_items = [1, 2] |> repeat(3)
  assert repeated_items == [1, 2, 1, 2, 1, 2]
  let repeated = source("x") |> repeat(0)
  assert repeated == []
  let ranged = source(10) |> range(end: setting("E", 1), start: setting("S", 4))
  assert ranged == [4, 3, 2]
  assert pulls == 0
  assert closed == 0
  let shuffled = source("x") |> shuffle(seed: setting("H", -1))
  assert shuffled == ["x", "x"]
  assert pulls == 2
  assert closed == 1
  assert settings == "ESH"
  let permutation = [1, 2, 3, 4, 5] |> shuffle(seed: 1)
  print ${permutation[0]} ${permutation[1]} ${permutation[2]} ${permutation[3]} ${permutation[4]}
}
