error Failure = Raised
pure consume(value: Error) -> Str { value.message }
pure fields_first(value) -> Str {
  let code = value.errno ?? 0
  consume(value)
}
let invalid = fields_first({errno: null, message: "record"})
