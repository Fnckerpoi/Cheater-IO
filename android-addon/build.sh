#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_SDK_ROOT:?Set ANDROID_SDK_ROOT}"
build_tools="$sdk/build-tools/36.0.0"
android_jar="$sdk/platforms/android-36/android.jar"
firmware_src=../firmware-research/strix-1.0.5.5/src
ota_candidate="${TURBO_TAP1_CANDIDATE:?Set TURBO_TAP1_CANDIDATE to the absolute path of the released TAP1-TEST-01 ZIP}"
[[ -f "$ota_candidate" ]] || { echo "Missing TAP1 candidate: $ota_candidate" >&2; exit 1; }
mkdir -p build/classes build/test build/dex
javac -encoding UTF-8 -d build/test src/com/turboio/addon/host/HostBusiness.java tests/HostBusinessTest.java
java -cp build/test com.turboio.addon.HostBusinessTest
node tests/HostProfilesTest.mjs
node tests/HostBuildTest.mjs
node tests/PackageCliTest.mjs
node tests/OtaHooksTest.mjs
TURBO_OFFICIAL_LIBAPP="${TURBO_OFFICIAL_LIBAPP:-}" node tests/OfficialOtaSourceTest.mjs
python3 tests/ApkAssemblyTest.py
python3 tests/Tmg4AssetsTest.py
python3 tests/Tmg4SourceSelectionTest.py
python3 tests/TtsManifestTest.py
python3 tests/BackgroundManifestTest.py
python3 tests/NewsRemovalTest.py
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/scada/{ScadaReading,ScadaPacketCodec,ScadaReplayGuard,ScadaProximity,ScadaReplayHistory,ScadaSampleTime}.java tests/scadable/*.java
java -cp build/test com.turboio.addon.ScadaPacketCodecTest
java -cp build/test com.turboio.addon.ScadaReplayGuardTest
java -cp build/test com.turboio.addon.ScadaProximityTest
java -cp build/test com.turboio.addon.ScadaDurabilityTimeTest
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/common/BoundedJson.java src/com/turboio/addon/cards/{CardCodec,CardEnvelope,CardTransport}.java src/com/turboio/addon/scada/{ScadaCardController,ScadaReading}.java tests/scadacard/*.java
java -cp build/test com.turboio.addon.ScadaCardControllerTest
mkdir -p build/test/focus-golden
cc -Wall -Wextra -Werror -I"$firmware_src/focus-v1" tests/focus_golden.c "$firmware_src/focus-v1/focus.c" -o build/test/focus-golden/generate
build/test/focus-golden/generate build/test/focus-golden
javac -encoding UTF-8 -d build/test src/com/turboio/addon/focus/FocusCodec.java tests/FocusCodecTest.java
java -cp build/test FocusCodecTest build/test/focus-golden
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/transfer/TransferGate.java tests/TransferGateTest.java
java -cp build/test TransferGateTest
mkdir -p build/test-host-events
javac -encoding UTF-8 -d build/test src/com/turboio/addon/app/LauncherMeta.java tests/LauncherMetaTest.java
java -cp build/test com.turboio.addon.LauncherMetaTest
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test-host-events tests/hostevents/*.java tests/musicflow/SystemClock.java src/com/turboio/addon/transfer/NativeTransfer.java src/com/turboio/addon/host/HostSymbols.java
java -cp build/test-host-events:build/test com.turboio.addon.HostEventTest
"${TURBO_SDK_PYTHON:-python3}" tests/app_golden.py
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/common/{BoundedJson,SharedCodec,CustomEnvelope}.java src/com/turboio/addon/app/AppCodec.java tests/AppCodecTest.java
java -cp build/test AppCodecTest ../app-gallery build/test/app-golden
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test tests/CustomEnvelopeTest.java
java -cp build/test CustomEnvelopeTest
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/ota/{OtaFrame,OtaPackage,OtaProfile,OtaFirmwareCatalog,OtaRecoveryGuard,OtaSession}.java tests/OtaTest.java tests/OtaRecoveryGuardTest.java
java -cp build/test com.turboio.addon.OtaRecoveryGuardTest
java -cp build/test com.turboio.addon.OtaTest "$ota_candidate"
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/ota/OfficialOtaFeed.java tests/OfficialOtaFeedTest.java
java -cp build/test com.turboio.addon.OfficialOtaFeedTest "$ota_candidate"
javac -encoding UTF-8 -cp build/test -d build/test tests/OfficialOtaDirectoryTest.java
java -cp build/test com.turboio.addon.OfficialOtaDirectoryTest "$ota_candidate"
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/ota/OfficialOtaGate.java tests/OfficialOtaGateTest.java
java -cp build/test com.turboio.addon.OfficialOtaGateTest "$ota_candidate"
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/ota/OfficialOtaPreflightPoll.java tests/OfficialOtaPreflightPollTest.java
java -cp build/test com.turboio.addon.OfficialOtaPreflightPollTest
mkdir -p build/test-ota-flow
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test-ota-flow tests/otaflow/*.java src/com/turboio/addon/ota/OtaController.java
java -cp build/test-ota-flow:build/test com.turboio.addon.OtaControllerTest "$ota_candidate"
java -cp build/test-ota-flow:build/test com.turboio.addon.OtaControllerTest unused recovery
java -cp build/test-ota-flow:build/test com.turboio.addon.OtaInstallGuardTest "$ota_candidate"
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/cards/{CardCodec,CardEnvelope}.java tests/CardCodecTest.java
java -cp build/test CardCodecTest build/test/card-golden
cc -Wall -Wextra -Werror -I"$firmware_src/dashboard-editor-v1" tests/card_native.c "$firmware_src/dashboard-editor-v1/editor.c" -o build/test/card-native
build/test/card-native build/test/card-golden
mkdir -p build/test-card-flow
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test-card-flow tests/cardflow/*.java src/com/turboio/addon/cards/CardTransport.java
java -cp build/test-card-flow:build/test com.turboio.addon.CardFlowTest
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/assistant/ChatPolicy.java tests/ChatPolicyTest.java
java -cp build/test ChatPolicyTest
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/voice/SpeechBuffer.java tests/SpeechBufferTest.java
java -cp build/test com.turboio.addon.SpeechBufferTest
mkdir -p build/test/music-golden
cc -Wall -Wextra -I"$firmware_src/music-runtime-v1" tests/music_golden.c "$firmware_src/music-runtime-v1/music.c" -o build/test/music-golden/generate
build/test/music-golden/generate build/test/music-golden
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/music/MusicCodec.java tests/MusicCodecTest.java
java -cp build/test com.turboio.addon.MusicCodecTest build/test/music-golden
mkdir -p build/test-music-flow
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test-music-flow tests/musicflow/*.java tests/hostevents/Log.java src/com/turboio/addon/music/MusicBridge.java
java -cp build/test-music-flow:build/test com.turboio.addon.MusicFlowTest
mkdir -p build/test-focus-flow
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test-focus-flow tests/musicflow/{Context,SharedPreferences,SystemClock}.java tests/focusflow/*.java src/com/turboio/addon/focus/FocusController.java
java -cp build/test-focus-flow:build/test com.turboio.addon.FocusFlowTest
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/reader/ReaderCodec.java src/com/turboio/addon/captions/CaptionText.java src/com/turboio/addon/common/BoundedWebSocket.java tests/ReaderCaptionTest.java
java -cp build/test com.turboio.addon.ReaderCaptionTest build/test/reader-golden
mkdir -p build/test-reader-flow
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test-reader-flow tests/musicflow/{Context,SharedPreferences,SystemClock,NativeTransfer}.java tests/readerflow/*.java src/com/turboio/addon/reader/ReaderBridge.java
java -cp build/test-reader-flow:build/test com.turboio.addon.ReaderFlowTest
cc -Wall -Wextra -I"$firmware_src/weread-v1" tests/reader_native.c "$firmware_src/weread-v1/reader.c" -o build/test/reader-native
build/test/reader-native build/test/reader-golden
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/navigation/NavCore.java tests/NavCoreTest.java
java -cp build/test NavCoreTest
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/navigation/NavSessionPolicy.java tests/NavSessionPolicyTest.java
java -cp build/test NavSessionPolicyTest
javac -encoding UTF-8 -source 8 -target 8 -d build/test src/com/turboio/addon/navigation/NavCore.java src/com/turboio/addon/navigation/NavSimulation.java tests/NavSimulationTest.java
java -cp build/test NavSimulationTest
mkdir -p build/test/nav-golden
cc -Wall -Wextra -Werror -I"$firmware_src/navigation-runtime-v1" tests/nav_golden.c "$firmware_src/navigation-runtime-v1/nav_runtime.c" -o build/test/nav-golden/generate
build/test/nav-golden/generate build/test/nav-golden
javac -encoding UTF-8 -source 8 -target 8 -cp build/test -d build/test src/com/turboio/addon/navigation/{NativeNavCodec,NativeNavSession,NativeNavRoute}.java tests/NativeNavTest.java
java -cp build/test NativeNavTest build/test/nav-golden
python3 tmg4_sources.py build/tmg4-sources.txt
tmg4_classes="$(mktemp -d "${TMPDIR:-/tmp}/tmg4-classes.XXXXXXXX")"
javac -encoding UTF-8 -source 8 -target 8 -cp "$android_jar" -d "$tmg4_classes" @build/tmg4-sources.txt
jar cf build/turboio-addon.jar -C "$tmg4_classes" .
"$build_tools/d8" --lib "$android_jar" --min-api 29 --output build/dex build/turboio-addon.jar
shasum -a 256 build/dex/classes.dex
