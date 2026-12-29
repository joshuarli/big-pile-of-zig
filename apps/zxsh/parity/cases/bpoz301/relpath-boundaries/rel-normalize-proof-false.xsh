let computed=p"/outside/../x"
if computed is RelPath { print ${computed.normalize()} } else { print "outside" }
