pure show(value) { f"{value}" }
pure wrapped(value) { show(value) }
print wrapped([1])
