error Failure = First | Second
pure status(failure) -> Int { match failure { Failure.First => 1 } }
