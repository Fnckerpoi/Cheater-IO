package com.turboio.addon;

/** Compatibility names for callers that use the profile-validated HostSymbols contract. */
final class HostAbi {
    final String version;

    private HostAbi(String version){this.version=version;}

    // 579/586 use x0 and 609 uses a1. All three share the jc.h business enum.
    private static volatile String installed;
    static void bindRelease(String name, int code){
        if ("1.1.5".equals(name) && code == 609) installed = "1.1.5";
        else if ("1.1.1".equals(name) && code == 586) installed = "1.1.1";
        else if ("1.1.0".equals(name) && code == 579) installed = "1.1.0";
        else installed = null;
    }
    static String release(){
        String abi = get().version;
        if (!"1.1.0".equals(abi) && !"1.1.5".equals(abi)) return abi;
        String actual = installed;
        if (actual == null || "1.1.5".equals(abi) != "1.1.5".equals(actual))
            throw new IllegalStateException("Unrecognized jc.h host release");
        return actual;
    }

    static HostAbi get(){
        switch(business()){
            case "P3.h":return new HostAbi("1.0.5");
            case "j4.h":return new HostAbi("1.0.7");
            case "vb.h":return new HostAbi("1.0.20");
            case "lc.h":return new HostAbi("1.0.30");
            case "wb.h":return new HostAbi("1.0.36");
            case "jc.h":return new HostAbi("com.ffalconxr.mercury.coreconnect.a1".equals(message()) ? "1.1.5" : "1.1.0");
            default:throw new IllegalStateException("Unsupported host ABI");
        }
    }

    static String androidLabel(){
        try{return "ANDROID "+release();}
        catch(IllegalStateException unsupported){return "ANDROID";}
    }

    static String manager(){
        try{return HostSymbols.MANAGER_CLASS;}
        catch(LinkageError e){throw new IllegalStateException("Unsupported host ABI",e);}
    }
    static String message(){manager();return HostSymbols.PACKET_CLASS;}
    static String priority(){manager();return HostSymbols.PRIO_ENUM_CLASS;}
    static String business(){manager();return HostSymbols.BIZ_ENUM_CLASS;}
    static String error(){manager();return HostSymbols.ERROR_ENUM_CLASS;}
    static String core(){manager();return HostSymbols.SMALL_FILE_CLASS;}
    static String send(){manager();return HostSymbols.METHOD_SEND_PACKET;}
    static String file(){manager();return HostSymbols.METHOD_SEND_FILE;}
    /** Manager singleton field: h through 1.0.36, i on 1.1.0 (coreconnect/y.smali:22 public static volatile i). */
    static String managerField(){manager();return HostSymbols.FIELD_MANAGER_SINGLETON;}
    /** Device connected probe: b() through 1.0.36, c() on 1.1.0 (coreconnect/i0.smali:178; b() is the device name there). */
    static String deviceConnected(){manager();return HostSymbols.METHOD_DEVICE_CONNECTED;}
}
