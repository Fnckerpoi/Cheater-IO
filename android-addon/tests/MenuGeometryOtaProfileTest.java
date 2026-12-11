package com.turboio.addon;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.io.IOException;

public final class MenuGeometryOtaProfileTest {
    public static void main(String[] args) throws Exception {
        byte[] bytes = Files.readAllBytes(Paths.get(args[0]));
        OtaProfile selected = OtaProfile.forOfficialHost("1.0.36");
        if (!"T10722-CROWN2-R2-MENU-GEOMETRY".equals(selected.token) || selected.pins().length != 20)
            throw new AssertionError("candidate selection or inventory");
        if (!selected.acceptsSource("Strix OS 1.0.7.22") || selected.acceptsSource("Strix OS 1.0.7.15") || !selected.acceptsQuery("01.00.07.0022") || selected.acceptsQuery("01.00.07.0015"))
            throw new AssertionError("device or discovery evidence");
        if (OtaProfile.fromJournal(selected.sha, selected.token) != selected || OtaProfile.fromJournal(OtaProfile.CROWN2_R2_10722.sha, "T10722-CROWN2-R2") != OtaProfile.CROWN2_R2_10722)
            throw new AssertionError("candidate journal identity");
        OtaPackage candidate = OtaPackage.verify(bytes, selected);
        OfficialOtaGate gate = new OfficialOtaGate(peer -> true, selected);
        gate.bind("peer");
        try { gate.arm(candidate, "peer", selected.token, 1000L); throw new AssertionError("preflight bypassed"); } catch (IllegalStateException expected) {}
        if (gate.phase() != OfficialOtaGate.Phase.LOCKED) throw new AssertionError("gate not locked");
        try (OfficialOtaFeed feed = new OfficialOtaFeed(() -> 1000L, () -> true, true, selected)) {
            feed.start(0);
            feed.arm(bytes);
            if (!feed.armed()) throw new AssertionError("candidate feed");
        }
        try { OtaPackage.verify(bytes, OtaProfile.CROWN2_R2_10722); throw new AssertionError("new archive matched old profile"); } catch (IOException expected) {}
        bytes[0] ^= 1;
        try { OtaPackage.verify(bytes, selected); throw new AssertionError("changed archive accepted"); } catch (IOException expected) {}
        System.out.println("Menu geometry candidate: archive, 20 members, feed, identity and isolation verified");
    }
}
