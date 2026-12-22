package com.turboio.addon;

import java.io.File;
import java.util.List;

public final class HostSymbolsProbe {
    public static void main(String[] args) throws Exception {
        String expectedVersion = args[0];
        if (expectedVersion.equals("reject")) {
            try {
                String manager = HostSymbols.MANAGER_CLASS;
                throw new AssertionError("Accepted invalid host " + manager);
            } catch (ExceptionInInitializerError e) {
                if (!(e.getCause() instanceof IllegalStateException)) throw e;
            }
            if (!"ANDROID".equals(HostAbi.androidLabel())) throw new AssertionError("Unknown host label");
            return;
        }
        if (expectedVersion.equals("1.1.5")) {
            HostAbi.bindRelease("1.1.1", 586);
            if (!"ANDROID".equals(HostAbi.androidLabel())) throw new AssertionError("Old release on new ABI");
            HostAbi.bindRelease("1.1.5", 586);
            if (!"ANDROID".equals(HostAbi.androidLabel())) throw new AssertionError("Wrong 609 code");
            HostAbi.bindRelease("1.1.5", 609);
        }
        if (expectedVersion.equals("1.1.0")) {
            HostAbi.bindRelease("1.1.5", 609);
            if (!"ANDROID".equals(HostAbi.androidLabel())) throw new AssertionError("609 on old ABI");
            HostAbi.bindRelease("1.1.1", 579);
            if (!"ANDROID".equals(HostAbi.androidLabel())) throw new AssertionError("Mixed release accepted");
            HostAbi.bindRelease("1.1.1", 586);
            if (!"ANDROID 1.1.1".equals(HostAbi.androidLabel())) throw new AssertionError("Wrong 586 label");
            HostAbi.bindRelease("1.1.0", 579);
        }
        String label = HostAbi.androidLabel();
        if (!("ANDROID " + expectedVersion).equals(label)) throw new AssertionError("Unexpected label " + label);
        String version = HostAbi.get().version;
        if (!expectedVersion.equals(version)) throw new AssertionError("Unexpected host version " + version);
        if (version.equals("1.0.20") || version.equals("1.0.30") || version.equals("1.0.36") || version.equals("1.1.0") || version.equals("1.1.5")) {
            exerciseCoreconnect(version);
        } else {
            String manager = version.equals("1.0.7") ? "Y3.u" : "E3.u";
            if (!manager.equals(HostAbi.manager())) throw new AssertionError(HostAbi.manager());
        }
    }

    private static void exerciseCoreconnect(String version) throws Exception {
        // 1.1.0 (579) renamed the manager singleton h -> i and the device connected probe b() -> c().
        boolean modern = version.equals("1.1.0") || version.equals("1.1.5");
        String singleton = modern ? "i" : "h", connected = modern ? "c" : "b";
        if (!singleton.equals(HostSymbols.FIELD_MANAGER_SINGLETON) || !connected.equals(HostSymbols.METHOD_DEVICE_CONNECTED)
                || !singleton.equals(HostAbi.managerField()) || !connected.equals(HostAbi.deviceConnected())) {
            throw new AssertionError("Wrong versioned singleton/connected names for " + version);
        }
        Class<?> managerClass = NavReflect.type(HostAbi.manager());
        Object manager = NavReflect.field(managerClass, HostSymbols.FIELD_MANAGER_SINGLETON);
        List<?> devices = (List<?>) NavReflect.call(managerClass, HostSymbols.METHOD_GET_DEVICES);
        Object device = devices.get(0);
        String peer = (String) NavReflect.field(device, "a");
        if (!"peer".equals(peer) || !Boolean.TRUE.equals(NavReflect.call(device, HostSymbols.METHOD_DEVICE_CONNECTED))) {
            throw new AssertionError("Wrong connected device");
        }
        Object business = NavReflect.call(NavReflect.type(HostAbi.business()), "valueOf", "AI_SUBTITLE");
        Object priority = NavReflect.call(NavReflect.type(HostAbi.priority()), "valueOf", "NORMAL");
        Object packet = NavReflect.make(HostAbi.message(), new byte[]{42}, "id", peer, business,
                                        null, priority, false, false, null, null);
        Object callback = NavReflect.proxy("kotlin.jvm.functions.Function2", (name, args) -> {});
        NavReflect.call(manager, HostAbi.send(), packet, callback);
        if (NavReflect.field(manager, "sent") != packet || !peer.equals(NavReflect.field(packet, "b"))) {
            throw new AssertionError("Wrong packet dispatch");
        }
        Object sendFailure = NavReflect.field(NavReflect.type(HostAbi.error()), HostSymbols.FIELD_ERROR_SEND_FAILED);
        if (!"MESSAGE_SEND_FAILED".equals(((Enum<?>) sendFailure).name())) throw new AssertionError("Wrong error callback value");
        Object small = NavReflect.field(NavReflect.type(HostAbi.core()), HostSymbols.FIELD_SMALL_CORE);
        Object id = NavReflect.call(manager, HostAbi.file(), new File("fixture"), peer, small, "file-id");
        if (!"file-id".equals(id)) throw new AssertionError("Wrong file dispatch");
    }
}
