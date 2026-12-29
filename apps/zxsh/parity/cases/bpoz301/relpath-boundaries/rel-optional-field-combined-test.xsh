type Row={path:Path?}
let row:Row={path:p"a/b"}
if row.path!=null and row.path is RelPath { print ${row.path.parent()} }
