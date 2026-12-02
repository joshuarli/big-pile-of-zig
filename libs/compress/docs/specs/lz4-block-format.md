# Raw LZ4 block format

An LZ4 block is a sequence of literal runs and backward matches. The caller
supplies the encoded block and the decoded length. A block carries neither
framing metadata nor a checksum.

A token encodes both lengths. Its upper nibble encodes the literal length.
After the literal bytes, a little-endian 16-bit offset locates the match in
the output already written. The lower nibble encodes the match length minus
four. A length nibble of 15 is extended by adding bytes through the first
byte below 255. A match can overlap its destination. The final token carries
literals only.

The [pinned LZ4 block specification](https://github.com/lz4/lz4/blob/5a6e92db8ba05acf5f5b58c07a26875ec2214fc2/doc/lz4_Block_format.md)
defines the end-of-block constraints and safe decoding checks.
