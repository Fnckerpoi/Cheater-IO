package com.turboio.addon;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Collections;

public final class Crown2R2AuthorizationTest {
    private static final OtaProfile R2 = OtaProfile.CROWN2_R2_10715;
    private static final OtaProfile ORIGINAL = OtaProfile.CROWN2_10715;
    private static final String PEER = "paired-glasses";

    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private static void readback(OfficialOtaGate gate, int type, Object reply, long now) {
        check(gate.outbound(PEER, OtaFrame.encode(type, null, null), now, true, true), "Read-only query rejected");
        gate.inbound(PEER, OtaFrame.encode(type, reply, null), now + 1);
    }

    private static void preflight(OfficialOtaGate gate, String version, int battery, boolean idle, long now) {
        readback(gate, 1, OtaFrame.object("OsVersion", version, "OtaValidationState", "idle",
                "OtaValidationConfirmed", true, "PackageTypes", Collections.singletonList("files")), now);
        readback(gate, 2, OtaFrame.object("BatteryLevel", battery), now + 2);
        readback(gate, 11, OtaFrame.object("Result", idle), now + 4);
    }

    private static void expectDenied(OfficialOtaGate gate, OtaPackage archive, String peer, String token, long now) {
        try {
            gate.arm(archive, peer, token, now);
        } catch (IllegalStateException expected) {
            return;
        }
        throw new AssertionError("Grant issued with a mismatched candidate, peer, token or preflight");
    }

    public static void main(String[] args) throws Exception {
        OtaPackage old = OtaPackage.verify(Files.readAllBytes(Paths.get(args[0])), ORIGINAL);
        OtaPackage r2 = OtaPackage.verify(Files.readAllBytes(Paths.get(args[1])), R2);
        check(!R2.hasOfficialVersions() && !R2.acceptsQuery("01.00.07.0015"), "Unexpected online release mapping");
        check(OtaProfile.fromJournal(R2.sha, R2.token) == R2, "R2 journal identity");
        check(OtaProfile.fromJournal(ORIGINAL.sha, ORIGINAL.token) == ORIGINAL, "Historical journal identity");
        check(OtaProfile.fromJournal(ORIGINAL.sha, R2.token) == null, "Mixed journal identity");
        OfficialOtaGate originalGate = new OfficialOtaGate(ignored -> { throw new AssertionError("Unexpected start"); }, ORIGINAL);
        originalGate.bind(PEER);
        expectDenied(originalGate, old, PEER, ORIGINAL.token, 100);
        preflight(originalGate, ORIGINAL.version, 80, true, 200);
        expectDenied(originalGate, r2, PEER, ORIGINAL.token, 210);
        originalGate.arm(old, PEER, ORIGINAL.token, 210);
        originalGate.revoke();
        OfficialOtaGate gate = new OfficialOtaGate(ignored -> { throw new AssertionError("Unexpected start"); }, R2);
        gate.bind(PEER);
        expectDenied(gate, r2, PEER, R2.token, 100);
        preflight(gate, OtaPackage.VERSION, 80, true, 200);
        expectDenied(gate, r2, PEER, R2.token, 250);
        preflight(gate, R2.version, 49, true, 300);
        expectDenied(gate, r2, PEER, R2.token, 350);
        preflight(gate, R2.version, 80, false, 400);
        expectDenied(gate, r2, PEER, R2.token, 450);
        preflight(gate, R2.version, 80, true, 500);
        check(gate.readyToArm(550), "The verified 10715 device is not eligible for R2");
        expectDenied(gate, old, PEER, R2.token, 550);
        expectDenied(gate, r2, PEER, ORIGINAL.token, 550);
        expectDenied(gate, r2, "other-glasses", R2.token, 550);
        gate.arm(r2, PEER, R2.token, 550);
        check(gate.phase() == OfficialOtaGate.Phase.ARMED && !gate.pending(), "R2 grant did not arm");
        expectDenied(gate, r2, PEER, R2.token, 551);
        gate.revoke();
        expectDenied(gate, r2, PEER, R2.token, 550 + OfficialOtaGate.PREFLIGHT_TTL_MS);
        preflight(gate, R2.version, 80, true, 200000);
        gate.arm(r2, PEER, R2.token, 200010);
        gate.tick("other-glasses", 200011);
        check(!gate.active() && !gate.pending(), "Grant survived peer replacement");
        System.out.println("R2 grant and revocation passed with both real ZIPs, device checks and historical journals.");
    }
}
