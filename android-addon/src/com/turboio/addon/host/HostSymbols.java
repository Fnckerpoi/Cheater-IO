package com.turboio.addon;

import java.io.File;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.List;

public final class HostSymbols {
    public static final String MANAGER_CLASS, PACKET_CLASS, BIZ_ENUM_CLASS, PRIO_ENUM_CLASS;
    public static final String ERROR_ENUM_CLASS, SMALL_FILE_CLASS, METHOD_SEND_PACKET, METHOD_SEND_FILE;
    public static final String METHOD_GET_DEVICES, FIELD_ERROR_SEND_FAILED, FIELD_SMALL_CORE, METHOD_OTA_QUEUE;
    static {
        String[] s=resolve(HostSymbols.class.getClassLoader());
        MANAGER_CLASS=s[0]; PACKET_CLASS=s[1]; BIZ_ENUM_CLASS=s[2]; PRIO_ENUM_CLASS=s[3];
        ERROR_ENUM_CLASS=s[4]; SMALL_FILE_CLASS=s[5]; METHOD_SEND_PACKET=s[6]; METHOD_SEND_FILE=s[7];
        METHOD_GET_DEVICES=s[12]; FIELD_ERROR_SEND_FAILED=s[13]; FIELD_SMALL_CORE=s[14]; METHOD_OTA_QUEUE=s[15];
    }
    private static String[] names(int version) {
        if (version == 136) return new String[]{
            "com.ffalconxr.mercury.coreconnect.y", "com.ffalconxr.mercury.coreconnect.y0", "wb.h",
            "com.ffalconxr.mercury.coreconnect.b", "wb.a0", "xb.q", "v", "w", "wb.r0", "xb.p",
            "com.ffalconxr.mercury.coreconnect.i0", "com.ffalconxr.mercury.coreconnect.b1",
            "i", "MESSAGE_SEND_FAILED", "SmallCore", "s"
        };
        if (version == 130) return new String[]{
            "com.ffalconxr.mercury.coreconnect.w", "com.ffalconxr.mercury.coreconnect.v0", "lc.h",
            "com.ffalconxr.mercury.coreconnect.b", "lc.a0", "mc.q", "v", "w", "lc.r0", "mc.p",
            "com.ffalconxr.mercury.coreconnect.f0", "com.ffalconxr.mercury.coreconnect.y0",
            "i", "MESSAGE_SEND_FAILED", "SmallCore", "s"
        };
        if(version==120)return new String[]{"com.ffalconxr.mercury.coreconnect.w","com.ffalconxr.mercury.coreconnect.v0","vb.h","com.ffalconxr.mercury.coreconnect.b","vb.a0","wb.q","u","v","vb.r0","wb.p","com.ffalconxr.mercury.coreconnect.g0","com.ffalconxr.mercury.coreconnect.y0","i","MESSAGE_SEND_FAILED","SmallCore","s"};
        if(version==107)return new String[]{"Y3.u","Y3.S","j4.h","Y3.b","j4.A","k4.q","t","u","j4.Q","k4.p","Y3.C","Y3.V","g","r","b","o"};
        return new String[]{"E3.u","E3.Q","P3.h","E3.b","P3.A","Q3.q","u","v","P3.Q","Q3.p","E3.C","E3.V","g","r","b","o"};
    }
    private static Class<?> cls(String n,ClassLoader l)throws ClassNotFoundException{return Class.forName(n,false,l);}
    private static boolean present(String[] n,ClassLoader l)throws ClassNotFoundException {
        try{cls(n[0],l);return true;}catch(ClassNotFoundException absent){return false;}
    }
    private static void field(Class<?> c,String n,Class<?> t,boolean stat)throws ReflectiveOperationException{
        Field f=c.getField(n);if(f.getType()!=t||Modifier.isStatic(f.getModifiers())!=stat)throw new NoSuchFieldException(c.getName()+"."+n);
    }
    private static void method(Class<?> c,String n,Class<?> r,boolean stat,Class<?>...p)throws ReflectiveOperationException{
        Method m=c.getMethod(n,p);if(m.getReturnType()!=r||Modifier.isStatic(m.getModifiers())!=stat)throw new NoSuchMethodException(c.getName()+"."+n);
    }
    private static void contract(String[] n,ClassLoader l)throws ReflectiveOperationException{
        Class<?> manager=cls(n[0],l),packet=cls(n[1],l),biz=cls(n[2],l),prio=cls(n[3],l),error=cls(n[4],l),small=cls(n[5],l),opt=cls(n[8],l),listener=cls(n[9],l),device=cls(n[10],l),cb=cls("kotlin.jvm.functions.Function2",l);
        if(!biz.isEnum()||!prio.isEnum()||!error.isEnum()||!small.isEnum()||!listener.isAssignableFrom(manager))throw new NoSuchFieldException("host enum/listener contract");
        method(biz,"valueOf",biz,true,String.class);method(prio,"valueOf",prio,true,String.class);
        field(manager,"h",manager,true);method(manager,n[12],List.class,true);method(manager,n[6],void.class,false,packet,cb);
        method(manager,n[7],String.class,false,File.class,String.class,small,String.class);
        packet.getConstructor(byte[].class,String.class,String.class,biz,opt,cls(n[3],l),boolean.class,boolean.class,listener,cb);
        field(packet,"b",String.class,false);field(packet,"c",biz,false);field(packet,"e",byte[].class,false);field(packet,"k",cb,false);
        field(error,n[13],error,true);field(small,n[14],small,true);field(device,"a",String.class,false);method(device,"b",boolean.class,false);
        method(cls(n[11],l),n[15],void.class,true,packet);
    }
    private static String packetBusiness(String packetClass, ClassLoader loader) {
        try {
            return cls(packetClass, loader).getField("c").getType().getName();
        } catch (ReflectiveOperationException | LinkageError absent) {
            return null;
        }
    }
    static String[] resolve(ClassLoader loader) {
        try {
            String[] v136 = names(136), v130 = names(130), v120 = names(120), v107 = names(107), v105 = names(105);
            boolean coreconnect = present(v136, loader) || present(v120, loader), modern = present(v107, loader), legacy = present(v105, loader);
            if ((coreconnect ? 1 : 0) + (modern ? 1 : 0) + (legacy ? 1 : 0) != 1) {
                throw new IllegalStateException("Unknown or ambiguous host ABI");
            }
            String[] selected;
            if (coreconnect) {
                // Builds 309/523 use coreconnect.w/v0 while 554 uses coreconnect.y/y0 (with unrelated w/v0 still present).
                String biz136 = packetBusiness(v136[1], loader);
                String biz120 = packetBusiness(v120[1], loader);
                boolean m136 = v136[2].equals(biz136);
                boolean m130 = v130[2].equals(biz120);
                boolean m120 = v120[2].equals(biz120);
                if ((m136 ? 1 : 0) + (m130 ? 1 : 0) + (m120 ? 1 : 0) != 1) {
                    throw new IllegalStateException("Unknown or ambiguous host ABI");
                }
                selected = m136 ? v136 : (m130 ? v130 : v120);
            } else {
                selected = modern ? v107 : v105;
            }
            contract(selected, loader);
            return selected;
        } catch (ReflectiveOperationException | LinkageError e) {
            throw new IllegalStateException("Unsupported or incomplete host ABI", e);
        }
    }
    private HostSymbols(){}
}
