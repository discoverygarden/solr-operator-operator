# Build the manager binary
FROM docker.io/golang:1.26 AS builder
ARG TARGETOS
ARG TARGETARCH

WORKDIR /workspace
# Copy the Go Modules manifests
COPY go.mod go.mod
COPY go.sum go.sum
# cache deps before building and copying source so that we don't need to re-download as much
# and so that source changes don't invalidate our downloaded layer
RUN go mod download

# Copy the go source
COPY cmd/main.go cmd/main.go
COPY api/ api/
COPY internal/ internal/

# Build
# the GOARCH has not a default value to allow the binary be built according to the host where the command
# was called. For example, if we call make docker-build in a local env which has the Apple Silicon M1 SO
# the docker BUILDPLATFORM arg will be linux/arm64 when for Apple x86 it will be linux/amd64. Therefore,
# by leaving it empty we can ensure that the container and binary shipped on it will have the same platform.
RUN CGO_ENABLED=0 GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH} go build -a -o manager cmd/main.go

# --------------------------------------
# Package manifest: the final stage is distroless (no shell), so the builder prints what the
# shipped binary was linked with, read from the binary itself, to the build log as
#   DGI-PKG <arch> gostd <Go toolchain version, e.g. 1.26.0>
#   DGI-PKG <arch> gomod <module path> <module version>
#   DGI-PKG <arch> gomodcount <N>
# (a dependency replaced by another module prints the replacement; one replaced by a local
# directory prints nothing). gomodcount is counted in a second, separate pass over the same
# listing, so a reader can prove it got every gomod line of that arch.
# Security checks read versions from the image build's job log.
# Keep this right after `go build`; it always exits 0.
# --------------------------------------
RUN a=$(uname -m); \
  go version -m manager 2>/dev/null | awk -v a="$a" -F'\t' ' \
    function flush() { if (d != "") print "DGI-PKG", a, "gomod", d; d = "" } \
    NR == 1 { v = $0; sub(/^[^:]*:[ \t]*/, "", v); sub(/^go/, "", v); split(v, t, " "); if (t[1] != "") print "DGI-PKG", a, "gostd", t[1]; next } \
    $2 == "dep" { flush(); if ($4 != "") d = $3 " " $4; next } \
    $2 == "=>" { d = ($4 != "" ? $3 " " $4 : ""); next } \
    { flush() } \
    END { flush() }'; \
  go version -m manager 2>/dev/null | awk -v a="$a" -F'\t' ' \
    $2 == "dep" { n++ } \
    $2 == "=>" && $4 == "" { n-- } \
    END { print "DGI-PKG", a, "gomodcount", n + 0 }'; \
  true

# Use distroless as minimal base image to package the manager binary
# Refer to https://github.com/GoogleContainerTools/distroless for more details
FROM gcr.io/distroless/static:nonroot
WORKDIR /
COPY --from=builder /workspace/manager .
USER 65532:65532

ENTRYPOINT ["/manager"]
