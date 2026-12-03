pure combine(left = 1, right = 2) -> Int { left + right }
let shared = combine
print ${shared.call(extra: 9)}
