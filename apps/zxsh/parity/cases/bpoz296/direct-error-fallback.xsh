error FallbackError = invalid(message: Str)

let direct = Err(FallbackError.invalid("direct")) ?? { |failure|
  failure.message
}
print direct.trim()

let decorated = Err(FallbackError.invalid("decorated")) ?? { |failure|
  f"{failure.message}!"
}
print decorated

let source: Result[Str, FallbackError] = Err(FallbackError.invalid("annotated"))
let annotated = source ?? { |failure| failure.message }
print annotated
