error Failure = Bad(code: Int)

pure positional() -> Failure { .Bad(7) }
pure named() -> Failure { .Bad(code: 8) }
pure through_err() -> Result[Int, Failure] { Err(.Bad(code: 9)) }

test test_target_typed_error_payloads {
  let _ = positional()
  let _ = named()
  let _ = through_err()
}
