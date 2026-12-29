let computed=p"share/doc"
if computed is RelPath { let rel:RelPath=computed; print ${rel.parent()} }
