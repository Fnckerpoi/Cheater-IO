package com.turboio.addon;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.io.IOException;

/** Offline admission proof for the 1.0.8.13 CROWN2-R2 candidate on Android 1.1.0 (579). */
public final class Crown2R210813OtaProfileTest {
    public static void main(String[] args) throws Exception {
        byte[] bytes = Files.readAllBytes(Paths.get(args[0]));
        OtaProfile selected = OtaProfile.forOfficialHost("1.1.0");
        if (!"T10813-CROWN2-R2".equals(selected.token) || selected.pins().length != 24)
            throw new AssertionError("candidate selection or inventory");
        if (selected.zipSize != 11379489 || selected.apSize != 9465368)
            throw new AssertionError("candidate measured sizes");
        if (!"T10813-CROWN2-R2-lab.zip".equals(selected.archiveFileName()) || !"Strix_OS_1.0.8.13".equals(selected.directory))
            throw new AssertionError("candidate archive identity");
        if (!selected.acceptsSource("Strix OS 1.0.8.13") || selected.acceptsSource("Strix OS 1.0.7.22")
                || !selected.acceptsQuery("01.00.08.0013") || selected.acceptsQuery("01.00.07.0022"))
            throw new AssertionError("device or discovery evidence");
        if (!"0100080013".equals(selected.queryVersionName()) || selected.queryVersionCode() != 100080013)
            throw new AssertionError("discovery version mapping");
        if (OtaProfile.fromJournal(selected.sha, selected.token) != selected
                || OtaProfile.fromJournal(OtaProfile.CROWN2_R2_10722.sha, "T10722-CROWN2-R2") != OtaProfile.CROWN2_R2_10722)
            throw new AssertionError("candidate journal identity");
        OtaPackage candidate = OtaPackage.verify(bytes, selected);
        if (candidate.size("nuttx_ap.bin") != 9465368 || BoundedJson.list(candidate.manifest()).size() != 23)
            throw new AssertionError("candidate AP or manifest inventory");
        OfficialOtaGate gate = new OfficialOtaGate(peer -> true, selected);
        gate.bind("peer");
        try { gate.arm(candidate, "peer", selected.token, 1000L); throw new AssertionError("preflight bypassed"); } catch (IllegalStateException expected) {}
        if (gate.phase() != OfficialOtaGate.Phase.LOCKED) throw new AssertionError("gate not locked");
        try (OfficialOtaFeed feed = new OfficialOtaFeed(() -> 1000L, () -> true, true, selected)) {
            feed.start(0);
            feed.arm(bytes);
            if (!feed.armed()) throw new AssertionError("candidate feed");
        }
        try { OtaPackage.verify(bytes, OtaProfile.CROWN2_R2_10722); throw new AssertionError("10813 archive matched 10722 profile"); } catch (IOException expected) {}
        try { OtaPackage.verify(bytes, OtaProfile.forOfficialHost("1.0.36")); throw new AssertionError("10813 archive matched menu-geometry profile"); } catch (IOException expected) {}
        bytes[0] ^= 1;
        try { OtaPackage.verify(bytes, selected); throw new AssertionError("changed archive accepted"); } catch (IOException expected) {}
        OtaProfile legacy = OtaProfile.forOfficialHost("1.0.36");
        if (!"T10722-CROWN2-R2-MENU-GEOMETRY".equals(legacy.token) || legacy.pins().length != 20 || legacy.zipSize != 10753876)
            throw new AssertionError("1.0.36 profile regressed");
        if (OtaProfile.forOfficialHost("1.0.30") != OtaProfile.CROWN2_10715 || OtaProfile.forOfficialHost("1.0.5") != OtaProfile.TAP1)
            throw new AssertionError("older host selection regressed");
        System.out.println("10813 CROWN2-R2 candidate: archive, 24 members, 23 manifest rows, feed, identity and cross-version isolation verified");
    }
}