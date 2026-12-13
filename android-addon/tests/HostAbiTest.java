package com.turboio.addon;

/** Run once per host:
 *  java HostAbiTest <message> <send> <file> <manager> <business> <core> <singletonField> <connectedMethod>
 *  The last two are version-specific: h/b through 1.0.36, i/c on 1.1.0. */
public final class HostAbiTest {
    public static void main(String[] a){
        HostAbi abi=HostAbi.get();
        String got=HostAbi.message()+" "+HostAbi.send()+" "+HostAbi.file()+" "+HostAbi.manager()+" "+HostAbi.business()+" "+HostAbi.core()
                +" "+HostAbi.managerField()+" "+HostAbi.deviceConnected();
        String want=String.join(" ",a);
        if(!got.equals(want))throw new AssertionError("host "+abi.version+": "+got+" != "+want);
        System.out.println("HostAbiTest "+abi.version+": "+got);
    }
}
