proc recover() [] -> Int {
  guard let value = "bad".parse_int() else { |_| return 7 }
  value
}
print ${recover()}
