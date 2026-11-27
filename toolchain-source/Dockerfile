FROM ubuntu:24.04@sha256:562111b88caa79c71391c0c4d3c2114a7d5c35915c20561fd893cb1e07929e6b

# Bootstrap HTTPS on the minimal base with the public ISRG Root X1 certificate.
# The Ubuntu archive keyring shipped in the base authenticates package indexes.
COPY ubuntu-archive-root.pem /usr/local/share/ubuntu-archive-root.pem
RUN sed -i 's|http://|https://|g' /etc/apt/sources.list.d/ubuntu.sources \
    && apt-get -o Acquire::https::CaInfo=/usr/local/share/ubuntu-archive-root.pem update \
    && DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::https::CaInfo=/usr/local/share/ubuntu-archive-root.pem install -y --no-install-recommends \
       ca-certificates iverilog=12.0-2build2 yosys=0.33-5build2 yosys-abc=0.33-5build2 \
       python3=3.12.3-0ubuntu2.1 patch=2.7.6-7build3 \
    && rm -rf /var/lib/apt/lists/*
