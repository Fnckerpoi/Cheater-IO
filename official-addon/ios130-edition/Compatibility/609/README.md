# 1.1.5 / 609 OTA compatibility baseline

This directory is a byte-for-byte source copy of `official-addon/ios107-edition`, the repository TMG2 OTA baseline. Standard baseline sources are left unchanged.

The only new source is `Compatibility/609/TIOOTA609Compatibility.{h,m}`. It recognizes the project host `com.duriea.CheaterIO` 1.1.5/609 and the exact T10822-CROWN-R3-lab archive identity. The result is compatibility metadata only. It does not authorize flashing or send frames.

Pinned candidate identity

- archive size `11539869`
- archive SHA-256 `33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1`
- base `1.0.8.22`
- version `01.00.08.0022`
