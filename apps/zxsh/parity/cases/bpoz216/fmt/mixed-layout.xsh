proc recover() -> Int {
  guard let value = "invalid".parse_int() else { | failure |
    # Keep the handler body and its comment.
    print ${failure.message}
    return 7
  }
  value
}

print recover()

let extra=1
