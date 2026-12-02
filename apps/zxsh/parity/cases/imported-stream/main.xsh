use replay_fixture as wire
let words = wire.replay("seen", 2) |> collect()
let numbers = wire.replay(9, 3) |> collect()
print ${words[0]} ${words[1]} ${numbers[2]}
