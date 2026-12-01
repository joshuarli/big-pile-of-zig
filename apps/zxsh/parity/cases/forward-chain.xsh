pure wrap(value) { forward(value) }
pure forward(value) { value }
print ${wrap("nested")}
