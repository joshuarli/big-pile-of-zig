pure f(flag: Bool) -> Int {
 while true { return if flag { break } else { 17 } }
}
print ${f(false)}
