pure sel(value) -> Int { if value != null { value.y } else { 0 } }
print ${sel({x: 1})}
