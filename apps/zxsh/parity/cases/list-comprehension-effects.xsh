proc display(value: Int) [io] -> Str { print $value; f"{value}" }
proc source() [io] -> List[Int] { print SOURCE; [3, 2, 1] }
let values = [display(n) for n in source()]
print ${values.join(",")}
