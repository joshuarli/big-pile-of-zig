error Broken = Bad(message:Str)
let direct = Err(Broken.Bad("x")) ?? 6
print $direct
