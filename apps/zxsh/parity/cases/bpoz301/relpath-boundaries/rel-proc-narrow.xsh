proc choose(computed:Path) -> Path { if computed is RelPath { return computed.parent() }; p"none" }
print ${choose(p"a/b")}
