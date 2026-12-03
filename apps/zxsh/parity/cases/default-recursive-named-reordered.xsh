proc value(label: Str, n: Int) [io] -> Int { print $label; n }
proc depth(left = 0, right = 2) [io] -> Int {
  if right == 0 { left } else { depth(right: value("right", right - 1), left: value("left", left + 1)) }
}
print ${depth()}
