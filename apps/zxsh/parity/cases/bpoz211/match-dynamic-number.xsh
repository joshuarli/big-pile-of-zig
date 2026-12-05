pure describe(value: Any) -> Str {
  match value {
    i is Int => f"int {i + 1}"
    f is Float => f"float {f + 0.5}"
    else => "other"
  }
}

print describe(json.decode("1")?)
print describe(json.decode("1.25")?)
print describe(json.decode("null")?)
