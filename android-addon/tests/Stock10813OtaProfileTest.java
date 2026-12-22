package com.turboio.addon;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Paths;

/** Input pair: original 10813 ZIP, then the same-version CROWN2-R2 ZIP. */
public final class Stock10813OtaProfileTest {
    private static void reject(byte[] bytes, OtaProfile profile) throws Exception {
        try { OtaPackage.verify(bytes, profile); }
        catch (IOException expected) { return; }
        throw new AssertionError("wrong archive accepted");
    }

    public static void main(String[] args) throws Exception {
        byte[] original = Files.readAllBytes(Paths.get(args[0]));
        byte[] experiment = Files.readAllBytes(Paths.get(args[1]));
        OtaProfile stock = OtaProfile.forOfficialHost("1.1.1");
        OtaProfile lab = OtaProfile.forOfficialHost("1.1.0");
        if (!"STOCK-10813".equals(stock.token) || stock.pins().length != 24
                || !"a5ec3bfdae446fdb7bdcdae1c1def7e13c3b76e903258297c02e8510741dccce".equals(stock.sha)
                || stock.zipSize != 11344686 || stock.apSize != 9381736
                || !stock.acceptsSource("Strix OS 1.0.8.13") || stock.acceptsSource("Strix OS 1.0.7.22")
                || !stock.acceptsQuery("01.00.08.0013") || stock.acceptsQuery("01.00.07.0022")
                || OtaProfile.fromJournal(stock.sha, stock.token) != stock
                || OtaProfile.fromJournal(lab.sha, stock.token) != null) throw new AssertionError("stock identity");
        OtaPackage pkg = OtaPackage.verify(original, stock);
        if (pkg.size("nuttx_ap.bin") != 9381736 || BoundedJson.list(pkg.manifest()).size() != 23)
            throw new AssertionError("stock contents");
        OtaPackage.verify(experiment, lab);
        reject(experiment, stock);
        reject(original, lab);
        OfficialOtaGate gate = new OfficialOtaGate(peer -> true, stock);
        gate.bind("peer");
        try { gate.arm(pkg, "peer", stock.token, 1000L); throw new AssertionError("missing preflight"); }
        catch (IllegalStateException expected) {}
        if (gate.phase() != OfficialOtaGate.Phase.LOCKED) throw new AssertionError("unlocked");
        try (OfficialOtaFeed feed = new OfficialOtaFeed(() -> 1000L, () -> true, true, stock)) {
            feed.start(0);
            feed.arm(original);
            if (!feed.armed()) throw new AssertionError("stock feed");
        }
        original[0] ^= 1;
        reject(original, stock);
        System.out.println("10813 stock PASS: 23 payloads, same-version isolation, gate, feed, corruption");
    }
}
