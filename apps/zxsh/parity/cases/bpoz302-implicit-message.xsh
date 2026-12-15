error ProofError = Usage(message: Str) | Other(code: Int)
print ${ProofError.Usage(message: "named").message}
print ${ProofError.Other(code: 2).message}
