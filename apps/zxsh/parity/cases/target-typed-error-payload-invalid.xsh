error Failure = Bad(code: Int)

pure wrong_arity() -> Failure { .Bad() }
pure wrong_type() -> Failure { .Bad(code: "wrong") }
