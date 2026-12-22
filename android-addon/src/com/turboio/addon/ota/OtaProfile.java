package com.turboio.addon;

import java.util.Arrays;

/** Immutable archive, discovery and device admission data for one firmware candidate. */
final class OtaProfile {
    private static final OtaProfile[] PROFILES = OtaFirmwareCatalog.load();
    static final OtaProfile TAP1 = required("TAP1-TEST-01");
    static final OtaProfile TVP2 = required("TVP2");
    static final OtaProfile TMIG1 = required("TMIG1");
    static final OtaProfile STOCK10611 = required("STOCK-1.0.6.11");
    static final OtaProfile TMG3_10611 = required("TMG3-1.0.6.11");
    static final OtaProfile TMG4_10611 = required("TMG4-10611");
    static final OtaProfile TMG4_1_10611 = required("TMG4.1-10611");
    static final OtaProfile TMG4_3_10611 = required("TMG4.3-10611");
    static final OtaProfile TMG5_10611 = required("TMG5-10611");
    static final OtaProfile CROWN2_10715 = required("T10715-CROWN2");
    static final OtaProfile CROWN2_R2_10715 = required("T10715-CROWN2-R2");
    static final OtaProfile CROWN2_R2_10722 = required("T10722-CROWN2-R2");
    static final OtaProfile CROWN2_R2_10813 = required("T10813-CROWN2-R2");
    static final OtaProfile CROWN2_R2_10822 = required("T10822-CROWN2-R2");
    static final OtaProfile TURBOPHOTO_R3 = required("TurboPhoto-R3");
    static final OtaProfile TNV1 = required("TNV1");
    static final OtaProfile ANIM60 = required("ANIM60");
    static final OtaProfile TMU1 = required("TMU1-session-fix");
    static final OtaProfile TWR1 = required("TWR1-WEB03-AP");
    static final OtaProfile TFP1 = required("TFP1-FOCUS04");
    static final OtaProfile TGR1 = required("TGR1-GLOBAL-01");
    static final OtaProfile TLC1 = required("TLC1-01");
    static final OtaProfile TMG2 = required("TMG2-CANDIDATE-NOT-APPROVED");
    static final OtaProfile TMG3_10512 = required("TMG3-CANDIDATE-NOT-APPROVED");
    static final OtaProfile TMG3_REPAIRED_10512 = required("TMG3-REPAIRED-127-01");
    static final OtaProfile TMG4_EARLY_10611 = required("TMG4-10611-7af9f2c9");
    static final OtaProfile TMIG2_VIDEO_R1 = required("TMIG2-VIDEO-R1");
    static final OtaProfile CROWN2_MENU_10715 = required("T10715-CROWN2-MENU-FINAL");
    static OtaProfile forOfficialHost(String version) {
        switch (version) {
            case "1.0.5": return TAP1;
            case "1.0.7": return TMIG1;
            case "1.0.20": return TMG5_10611;
            case "1.0.30": return CROWN2_10715;
            case "1.0.36": return required("T10722-CROWN2-R2-MENU-GEOMETRY");
            case "1.1.0": return CROWN2_R2_10813;
            case "1.1.1": return required("STOCK-10813");
            case "1.1.5": return required("STOCK-10822");
            default: throw new IllegalArgumentException("Unsupported OTA host " + version);
        }
    }

    final String token, version, name, sha, directory;
    final int zipSize, apSize;
    final ManifestBaseline originalManifest;
    private final String[] pins;
    private final String[] deviceVersions;
    private final String archiveFile;
    private final String alias;
    private final Discovery discovery;

    OtaProfile(String archiveFile, String alias, String directory, String[] deviceVersions, Discovery discovery,
               ManifestBaseline originalManifest, String token, String version, String name,
               int zipSize, int apSize, String sha, String[] pins) {
        this.archiveFile = archiveFile;
        this.alias = alias;
        this.directory = directory;
        this.deviceVersions = deviceVersions.clone();
        this.discovery = discovery;
        this.originalManifest = originalManifest;
        this.token = token;
        this.version = version;
        this.name = name;
        this.zipSize = zipSize;
        this.apSize = apSize;
        this.sha = sha;
        this.pins = pins.clone();
    }

    private static OtaProfile required(String token) {
        for (OtaProfile profile : PROFILES) if (profile.token.equals(token)) return profile;
        throw new IllegalStateException("Missing firmware profile " + token);
    }

    static OtaProfile[] localArchiveCandidates() {
        return Arrays.stream(PROFILES).filter(OtaProfile::hasLocalArchive).toArray(OtaProfile[]::new);
    }

    static OtaProfile fromJournal(String candidate, String token) {
        for (OtaProfile profile : PROFILES) {
            if (profile.hasLocalArchive() && profile.matchesJournal(candidate, token)) return profile;
        }
        return null;
    }

    boolean matchesJournal(String candidate, String token) { return sha.equals(candidate) && this.token.equals(token); }
    boolean hasLocalArchive() { return archiveFile != null; }
    String archiveFileName() { return archiveFile == null ? token + ".zip" : archiveFile; }
    String archiveAlias() { return alias; }
    String[] pins() { return pins.clone(); }
    String apSha() {
        for (String pin : pins) if (pin.startsWith("nuttx_ap.bin ")) return pin.substring(pin.lastIndexOf(' ') + 1);
        throw new IllegalStateException("Missing AP pin for " + token);
    }
    boolean hasOfficialVersions() { return discovery != null; }
    String queryVersionName() { return discovery == null ? null : discovery.responseName; }
    int queryVersionCode() { return discovery == null ? 0 : discovery.responseCode; }
    boolean acceptsQuery(String version) { return discovery != null && Arrays.asList(discovery.sourceVersions).contains(version); }
    boolean supportsDeviceAuthorization() { return deviceVersions.length > 0; }
    boolean acceptsSource(String version) { return Arrays.asList(deviceVersions).contains(version); }

    static final class Discovery {
        final String responseName;
        final int responseCode;
        private final String[] sourceVersions;

        Discovery(String responseName, int responseCode, String... sourceVersions) {
            this.responseName = responseName;
            this.responseCode = responseCode;
            this.sourceVersions = sourceVersions.clone();
        }
    }

    static final class ManifestBaseline {
        final int apSize;
        final String apMd5, sha;

        ManifestBaseline(int apSize, String apMd5, String sha) {
            this.apSize = apSize;
            this.apMd5 = apMd5;
            this.sha = sha;
        }
    }
}
