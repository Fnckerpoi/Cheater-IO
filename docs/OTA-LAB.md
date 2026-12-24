# iOS V2 OTA Lab

Branch: `ios-v2-ota-lab`
Baseline: `feat/ios609-from-523` at `c45d256`.

This branch is dedicated to iOS OTA firmware research. It contains the copied 523 OTA baseline plus the additive T10822 compatibility layer under `official-addon/ios130-edition/Compatibility/609/`. OTA experiments must stay isolated here and must not alter the standard iOS V2 application route.

Current candidate: `T10822-CROWN-R3-lab` for the S3 `1.0.8.22` family.

The compatibility layer validates host identity and exact archive identity. It does not authorize flashing or send device frames.
