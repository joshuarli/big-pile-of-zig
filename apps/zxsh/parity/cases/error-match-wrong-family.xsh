error Failure = First | Second
error Other = First | Second
pure status(failure) -> Int { match failure { Failure.First => 1, Other.Second => 2 } }
