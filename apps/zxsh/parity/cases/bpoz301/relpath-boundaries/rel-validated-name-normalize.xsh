let computed=p"a/b/../c"
if computed is RelPath { print ${computed.normalize()} }
