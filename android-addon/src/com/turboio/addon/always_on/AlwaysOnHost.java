package com.turboio.addon;
import android.content.Context;
import java.io.File;
import java.lang.reflect.*;
import java.util.*;

/** Reflection into the official always-on controller. The plugin field and both entry names are host-version
 * specific (smali-verified, never guessed):
 *   through 1.0.36: plugin field y, status k() -> Map, configureDump f(enabled,realtime,cached,events);
 *   1.1.0 (579): plugin field x (x4.smali:102 public volatile x:Lcom/rayneo/rayneo_venus_sdk_plugin/n;,
 *       written from w3.C at w3.smali:5466; x4.y is now a LinkedHashMap), status p() -> LinkedHashMap
 *       (n.smali:9710; keys dumpEnabled/dumpRealtimeAudio/dumpCachedAudio/dumpEvents come from u.f/u.g/u.h/u.i),
 *       configureDump g(ZZZZ)V (n.smali:6432 writes u.f/u.g/u.h/u.i in that order; the official debug entry
 *       u3.smali:5594 passes enabled,realtime,cached,events exactly like the old f).
 * Null / false when anything is missing. */
final class AlwaysOnHost {
    private AlwaysOnHost(){}
    /** True on the verified 579, 586 and 609 controllers; an unresolved ABI keeps the legacy names and fails closed below. */
    private static boolean renamed(){try{return "jc.h".equals(HostAbi.business());}catch(Throwable e){return false;}}
    private static Object controller(){
        try{Object p=TurboAddon.sdkPlugin();if(p==null)return null;Field y=p.getClass().getField(renamed()?"x":"y");return y.get(p);}catch(Throwable e){return null;}
    }
    static Map<?,?> status(){
        try{Object c=controller();if(c==null)return null;Method k=c.getClass().getMethod(renamed()?"p":"k");if(!Map.class.isAssignableFrom(k.getReturnType()))return null;Object r=k.invoke(c);return r instanceof Map?new LinkedHashMap<>((Map<?,?>)r):null;}catch(Throwable e){return null;}
    }
    /** iOS TIOAOSetAudioSaving: realtime + cached, never the event-text log; verified by reading the status back. */
    static boolean setSaving(boolean enabled){
        try{Object c=controller();if(c==null)return false;Method f=c.getClass().getMethod(renamed()?"g":"f",boolean.class,boolean.class,boolean.class,boolean.class);if(f.getReturnType()!=void.class)return false;
            f.invoke(c,enabled,true,true,false);return AlwaysOnAudio.verify(status(),enabled);}catch(Throwable e){return false;}
    }
    /** Same base the host uses: external files dir, else internal files dir. */
    static File base(Context c){Context app=c.getApplicationContext();File ext=app.getExternalFilesDir(null);return ext!=null?ext:app.getFilesDir();}
}
