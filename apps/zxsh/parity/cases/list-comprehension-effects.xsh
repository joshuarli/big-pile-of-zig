proc display(value: Int) [io] -> Str { print $value; f"{value}" }
let values = [display(n) for n in [3, 2, 1]]
print ${values.join(",")}
