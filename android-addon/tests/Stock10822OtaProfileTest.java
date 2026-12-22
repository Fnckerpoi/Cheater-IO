package com.turboio.addon;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Paths;

/** Arguments: 10822 stock, 10813 stock, 10813 CROWN2-R2, 10822 CROWN2-R2. */
public final class Stock10822OtaProfileTest {
    private static void reject(byte[] bytes, OtaProfile profile) throws Exception {
        try { OtaPackage.verify(bytes, profile); }
        catch (IOException expected) { return; }
        throw new AssertionError("wrong archive accepted");
    }

    public static void main(String[] args) throws Exception {
        byte[] zip = Files.readAllBytes(Paths.get(args[0]));
        OtaProfile stock = OtaProfile.forOfficialHost("1.1.5");
        if (!"STOCK-10822".equals(stock.token) || stock.pins().length != 24
                || !"329f84036737fbb76c21f9837bb9c01fc550f7ad185039ce97271fc02a1468d5".equals(stock.sha)
                || !"d386a2853a879bdbe2086f39681e68757720584780d552fb86de8e217b9cd3d4".equals(stock.apSha())
                || !"Strix-OS-1.0.8.22-original.zip".equals(stock.archiveFileName())
                || !"Strix_OS_1.0.8.22".equals(stock.directory)
                || stock.zipSize != 11501289 || stock.apSize != 9472576
                || !stock.acceptsSource("Strix OS 1.0.8.22") || stock.acceptsSource("Strix OS 1.0.8.13")
                || !stock.acceptsQuery("01.00.08.0022") || stock.acceptsQuery("01.00.08.0013")
                || !"0100080022".equals(stock.queryVersionName()) || stock.queryVersionCode() != 100080022
                || OtaProfile.fromJournal(stock.sha, stock.token) != stock) throw new AssertionError("10822 identity");
        OtaPackage pkg = OtaPackage.verify(zip, stock);
        if (pkg.size("nuttx_ap.bin") != stock.apSize || BoundedJson.list(pkg.manifest()).size() != 23)
            throw new AssertionError("10822 contents");
        OtaProfile lab = OtaProfile.CROWN2_R2_10822;
        byte[] candidate = Files.readAllBytes(Paths.get(args[3]));
        OtaPackage labPkg = OtaPackage.verify(candidate, lab);
        if (labPkg.size("nuttx_ap.bin") != 9556184 || lab.pins().length != 24
                || !lab.version.equals(stock.version) || lab.hasOfficialVersions() || lab.supportsDeviceAuthorization()
                || !"bf7b05e44c0b15589e4cee060c933282a7471780ea4d49fed391a1b44eb42592".equals(lab.sha)
                || OtaProfile.fromJournal(stock.sha, lab.token) != null
                || OtaProfile.fromJournal(lab.sha, stock.token) != null) throw new AssertionError("10822 lab isolation");
        reject(candidate, stock);
        reject(zip, lab);
        candidate[0] ^= 1;
        reject(candidate, lab);
        for (int i = 1; i <= 2; i++) {
            OtaProfile previous = OtaProfile.forOfficialHost(i == 1 ? "1.1.1" : "1.1.0");
            byte[] older = Files.readAllBytes(Paths.get(args[i]));
            OtaPackage.verify(older, previous);
            reject(older, stock);
            reject(older, lab);
            reject(zip, previous);
            if (OtaProfile.fromJournal(previous.sha, stock.token) != null
                    || OtaProfile.fromJournal(stock.sha, previous.token) != null) throw new AssertionError("mixed journal");
        }
        OfficialOtaGate gate = new OfficialOtaGate(peer -> true, stock);
        gate.bind("peer");
        try { gate.arm(pkg, "peer", stock.token, 1000L); throw new AssertionError("missing preflight"); }
        catch (IllegalStateException expected) {}
        if (gate.phase() != OfficialOtaGate.Phase.LOCKED) throw new AssertionError("unlocked");
        zip[zip.length / 2] ^= 1;
        reject(zip, stock);
        System.out.println("10822 stock PASS: 23 payloads, stock/lab isolation on 10822 and 10813, journal, gate, corruption");
    }
}
