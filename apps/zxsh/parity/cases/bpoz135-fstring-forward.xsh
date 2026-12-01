pure label(value) { f"[{value}]" }
pure relay(value) { label(value) }
print ${relay(7)} ${relay("text")}
