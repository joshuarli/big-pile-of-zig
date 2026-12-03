type Phantom[T] = {label: Str}
pure unresolved(box = Phantom(label: "empty")) -> Str { box.label }
print ${unresolved()}
