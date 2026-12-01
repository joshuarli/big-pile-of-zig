let value = "global"
pure wrap(value: Int) { later() }
pure later() { value }
print ${wrap(5)}
