pure sel(value) { if value != null { value.x } else { 0 } }
print ${sel({x: 3})} ${sel(null)}
