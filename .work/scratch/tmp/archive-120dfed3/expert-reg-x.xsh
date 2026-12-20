print (rx"(?u)\$\(eval\b".matches("$(evalé x)"))
print (rx"(?u)\s+".replace("test\u{1f}lint", with: " "))
print (rx"(?u)\d".matches("٣"))
print (rx"(?ui)\A(?:^clang-\d+$)\z".matches("CLANG-18"))
for pattern in [r"(?u)\A(?:^[)\z", r"(?ui)\A(?:^[)\z", r"[\z]", r"[a-\z]"] {
  if let Err(problem) = regex.compile(pattern) {
    print (problem.message)
  }
}
