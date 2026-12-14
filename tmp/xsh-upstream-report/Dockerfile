FROM oci.17166969.xyz/xsh/test@sha256:8adf5e3ff2ff0891fb6708a5116557317ab24bc53af2773b55bd807b1df75307
ADD --checksum=sha256:21955ed4033ccce37ed95c764c2a30ab9531cd941d973abcf891c8c9d7121ea1 https://codeload.github.com/laputa-systems/xsh/tar.gz/4f6e96e2d9196b42085061cd07d337c791340fc4 /tmp/xsh.tar.gz
RUN mkdir /src && tar xzf /tmp/xsh.tar.gz -C /src --strip-components=1
WORKDIR /src
RUN cargo build --locked --profile verification --bin xsh
RUN printf 'pure choose(flag: Bool, value) { return Err("bad") when flag; value }\n' > /tmp/repro.xsh && target/verification/xsh /tmp/repro.xsh
