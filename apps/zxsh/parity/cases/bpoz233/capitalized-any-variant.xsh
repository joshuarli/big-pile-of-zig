enum E { A, B }
enum F { C, D }
pure decode(value: Any) -> Bool { match value { C => true, else => false } }
print ${decode(C)} ${decode(A)} ${decode(3)}
