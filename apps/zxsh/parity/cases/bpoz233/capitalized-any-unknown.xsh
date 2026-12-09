pure decode(value: Any) -> Bool { match value { 1 => false, Foo => true } }
print ${decode(1)}
