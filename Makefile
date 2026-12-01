.PHONY: test lint clean verify-toolchain

test:
	sh ./zig build check test-xsh-contract test-unit

lint:
	sh ./zig build lint

clean:
	rm -rf .zig-cache zig-out

verify-toolchain:
	sums=$$(jaq -r '.tools.zig.assets[] | "\(.sha256)  \(.name)"' .github/tools.lock.json) && \
		printf '%s\n' "$$sums" | cmp - toolchain/SHA256SUMS
	cd toolchain && sha256sum -c SHA256SUMS
