proc default_value(label: Str, value: Int) [io] -> Int { print $label; value }
proc combine(left = default_value("left default", 1), right = default_value("right default", 2)) [io] -> Int { left + right }
let shared = combine
let named = shared
print ${named.call(left: 9)}
let options = {right: 8}
print ${shared.call(...options)}
