# Statically link the decoder so downloaded apps need neither Homebrew nor an external process.
if [ -z "${ZSTD_PREFIX:-}" ]; then
    ZSTD_PREFIX="$(brew --prefix zstd 2>/dev/null || true)"
fi
if [ ! -r "$ZSTD_PREFIX/lib/libzstd.a" ] || [ ! -r "$ZSTD_PREFIX/include/zstd.h" ]; then
    echo "Install zstd with 'brew install zstd' or set ZSTD_PREFIX to its installation directory." >&2
    exit 1
fi
ZSTD_FLAGS=(-I Sources/CZstd -Xcc "-I$ZSTD_PREFIX/include" "$ZSTD_PREFIX/lib/libzstd.a")
