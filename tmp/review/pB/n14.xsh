nominal type Package = {name: Str}
pure mk() -> Package { Package("a") }
print ${mk().name}
