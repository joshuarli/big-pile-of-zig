pure sel(value) { if value == null { 0 } else { value.x } }
print ${sel({x: 3})} ${sel(null)}
