##! Read arguments.
## Get the final byte argument.
export proc last() -> Str { args[1].utf8() ?? "invalid" }
