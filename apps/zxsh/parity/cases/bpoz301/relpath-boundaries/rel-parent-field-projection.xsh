type Row={path:Path}
let row:Row={path:p"share/doc"}
if row.path is RelPath { print ${row.path.parent()} }
