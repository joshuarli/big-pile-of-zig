let name = "default"
type Config = {name: Str = name}
let built = Config()
print $built.name
