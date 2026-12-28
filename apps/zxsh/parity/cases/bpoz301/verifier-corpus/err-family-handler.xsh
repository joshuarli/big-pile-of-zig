error Broken = Bad(message:Str)
let direct = Err(Broken.Bad("x")) ?? { |problem| problem.message }
print $direct
