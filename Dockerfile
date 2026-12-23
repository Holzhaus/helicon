# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# The builder runs natively on the build machine and cross-compiles for the target platform. Its
# Debian release has to match the one of the runtime image, because the binary links to glibc.
FROM --platform=$BUILDPLATFORM docker.io/library/rust:1.100-slim-trixie@sha256:bdf548b9314415469f081d13981d641e7720fb716ca288af2006993cdf8fd819 AS builder

ARG TARGETARCH
WORKDIR /src

# The bundled SoundTouch library needs a C++ compiler, and libclang to generate its bindings.
RUN case "$TARGETARCH" in \
        amd64) target=x86_64-unknown-linux-gnu; compiler=g++-x86-64-linux-gnu ;; \
        arm64) target=aarch64-unknown-linux-gnu; compiler=g++-aarch64-linux-gnu ;; \
        *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && echo "$target" > /target \
    && rustup target add "$target" \
    && apt-get update \
    && apt-get install --yes --no-install-recommends "$compiler" libclang-dev \
    && rm -rf /var/lib/apt/lists/*

# Embeds the dependency list in the binary, so that SBOM generators and scanners can see the
# crates it was built from.
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    cargo install --locked cargo-auditable@0.7.8

ENV CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER=x86_64-linux-gnu-gcc \
    CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
    CXX_x86_64_unknown_linux_gnu=x86_64-linux-gnu-g++ \
    CXX_aarch64_unknown_linux_gnu=aarch64-linux-gnu-g++

# rust-toolchain.toml is not copied: the image already provides the pinned Rust version, and the
# file would make rustup download additional components.
COPY Cargo.toml Cargo.lock ./
COPY src ./src

RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/src/target,sharing=locked \
    target="$(cat /target)" \
    && cargo auditable build --release --locked --target "$target" \
    && cp "target/$target/release/helicon" /helicon \
    && mkdir /data

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd

COPY --from=builder /helicon /usr/local/bin/helicon

# The home directory is writable for everyone, so that the container can run as the user who owns
# the music. Configuration, cache, log file and the default library are located below it.
COPY --from=builder --chmod=1777 /data /data
ENV HOME=/data

# Fail the build instead of production if the binary cannot run on this base.
RUN ["/usr/local/bin/helicon", "--version"]

WORKDIR /data
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/helicon"]
CMD ["--help"]
