pure f(n: Int?) -> Str {
 return match n {
 1 => "one"
 null => "absent"
 else => "other"
 }
}
print f(null)
