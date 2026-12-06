enum E { A, B }
pure decode(value: Any) -> Bool { match value { 1 => false, A | Foo => true } }
print ${decode(1)}
