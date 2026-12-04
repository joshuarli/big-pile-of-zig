pure project(value) { if value != null { value.parent() } else { null } }
print ${project("bad")}
