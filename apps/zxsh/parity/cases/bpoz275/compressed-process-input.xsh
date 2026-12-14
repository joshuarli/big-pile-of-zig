p"item".write("payload")?
run sh -c "touch -t 200001010000 item; COPYFILE_DISABLE=1 tar --format ustar -cf plain.tar item; gzip -n -c plain.tar > compressed.tar.gz"
let listing_input = run.stream --bytes /bin/cat compressed.tar.gz
let entries = archive.list(listing_input, .Tar)?.collect()
print ${entries.len()}
let extract_input = run.stream --bytes /bin/cat compressed.tar.gz
archive.extract(extract_input, p"destination", .Tar)?
print (p"destination/item".read_text()?)
