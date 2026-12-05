# Third-party components

## Android V2 and map data

The root PolyForm Noncommercial 1.0.0 license covers original Turbo IO material the project has authority to license. RayNeo and other product names identify interoperability targets. Vendor APKs, firmware, trademarks and services retain their respective rights. Previously granted MIT permissions remain in effect. [License history](docs/LICENSING.md)

The Shenzhen and Hong Kong map extracts are © OpenStreetMap contributors, licensed under ODbL 1.0. The data files retain their source metadata. The replay trace is synthetic. [Map attribution](android-addon/assets/maps/README.md)

## Experimental Strix OS 1.0.4.12 firmware artifacts

The `firmware-strix-1.0.4.12-turbophoto-r3` prerelease contains an experimental modified OTA archive, its AP image, and a locally repacked original-content baseline. Original firmware code, libraries, and resources remain copyrighted by RayNeo, Bestechnic, and their respective rights holders. These binaries are not original firmware source code and are not relicensed under the repository's PolyForm license. No official endorsement or guaranteed recovery is implied. Original research code follows the repository license. The embedded Turbo portrait was explicitly authorized for publication by its owner.

These are high-risk research specimens, not production firmware. Read `firmware-research/strix-1.0.4.12/docs/SAFETY.md` before handling them. The baseline is not a full flash backup or a validated unbrick image.

The `firmware-strix-1.0.4.12-tnv1` prerelease additionally provides the exact tested TNV1 navigation OTA archive and AP image, retaining the TDP1 display test tool. Only AP content differs from the 1.0.4.12 original payload baseline; the other 13 payloads are unchanged. These original-code/resource copyright and non-endorsement boundaries also apply. Read `firmware-research/strix-1.0.4.12/native-navigation/README.md`; rollback is not guaranteed. No personal merged/signed iOS package is included.

## TMU1 音乐 API 参考

Android 的 `MusicApi.java` 沿用了 Beans Music（XIaodou0416，提交 `f9881318caf774129205c3160510ef0dfa318adc`）的 API 编码实现。相关代码使用 MIT 许可，音乐、封面、歌词及网易云服务权利归其权利人。[随包 MIT 许可](android-addon/THIRD_PARTY_MUSIC_LICENSE.txt)

The `firmware-strix-1.0.4.12-tmu1` prerelease distributes the exact hardware-tested music OTA archive, retaining navigation, display and animation experiments. The firmware copyright and risk boundaries above apply equally; only AP payload content and its manifest Size/MD5 change. No account data or personal signing material is included, and original vendor firmware is not licensed as original project source.
