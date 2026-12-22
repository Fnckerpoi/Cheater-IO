# T10822 CROWN-R3 · 1.0.8.22

This directory holds the read-only firmware inputs used by the 609 preflight:

- `stock/Strix-OS-public-ip-xodkhtig-original.zip`: official stock update archive.
- `stock/Strix-OS-public-ip-xodkhtig-reconstructed.zip`: deterministic fallback built from the same 23 unchanged payloads plus the verified stock `nuttx_ap.bin`; it is used when the official archive is temporarily unavailable.
- `candidate/T10822-CROWN-R3-lab.zip`: CROWN-R3 candidate archive.

Expected sizes and SHA-256 values:

| Archive | Bytes | SHA-256 |
| --- | ---: | --- |
| official stock | 11,501,289 | 329f84036737fbb76c21f9837bb9c01fc550f7ad185039ce97271fc02a1468d5 |
| reconstructed stock | 11,496,504 | 20495a637133ef25d838ba2f5cd8e19fc8fb78150a6ffc3f184fe6ff0ef5aac0 |
| candidate | 11,539,869 | 33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1 |

The candidate has 24 ZIP entries. Excluding package metadata (`smf.json`) leaves 23 payload entries; only `nuttx_ap.bin` changes. The lab artifacts are for local read-only review and are never installed or flashed by this toolchain.
