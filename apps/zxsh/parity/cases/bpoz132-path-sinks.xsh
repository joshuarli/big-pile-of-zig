pure basename(value) { value.name() }
pure rendered(value) { value.display() }
assert basename(p"/tmp/example") == "example"
assert rendered(p"/tmp/example") == "/tmp/example"
