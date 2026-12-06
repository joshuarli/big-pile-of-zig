let image = p"/nonexistent/disk.img"
if let Err(e) = linux.partition_table(image) { print "partition_table ${e.message}" }
let part = {index: 1, start: 64, end: 127, size: 64, type: "83", uuid: "", name: ""}
if let Err(e) = linux.write_partition_table(image, {label: "dos", id: "", sector_size: 512, partitions: [part]}) { print "write ${e.message}" }
let table = linux.partition_table(image)?
print table.partitions[0].name
