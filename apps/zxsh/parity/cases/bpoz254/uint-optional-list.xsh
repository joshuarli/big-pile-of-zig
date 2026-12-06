let values: List[UInt?] = [1, null, 2]
print ${values.len()} ${values[1] ?? 7} ${values[2] ?? 7}
let plain: List[UInt] = [3, 4]
print ${plain[1]}
