var count = 0
while count < 3 {
  count += 1
  if count == 1 { break 1 } else { break "text" }
}
print $count
