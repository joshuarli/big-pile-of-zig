##! Callable alias fixture.
pure render(value: Str, prefix: Str = "label:") -> Str { prefix + value }
## Formats a value with a prefix.
export pure format(value: Str, prefix: Str = "label:") -> Str { render(value, prefix) }
print format(value: "one")
