error Failure = First | Second
error Other = First | Second
pure status(failure: Failure) -> Int { match failure { Other.First => 1, else => 2 } }
