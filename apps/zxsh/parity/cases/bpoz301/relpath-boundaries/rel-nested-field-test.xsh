type Inner={path:Path}
type Row={inner:Inner}
let row:Row={inner:{path:p"a/b"}}
if row.inner.path is RelPath { print ${row.inner.path.normalize()} }
