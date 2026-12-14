pure sel(value) { if value != null { value.x } else { "d" } }
print ${sel({x: "s"})} ${sel(null)}
