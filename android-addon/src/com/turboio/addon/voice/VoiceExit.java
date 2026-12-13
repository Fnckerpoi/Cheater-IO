package com.turboio.addon;
import java.lang.reflect.*;
import java.util.*;

/** Spoken exit phrases (iOS TIOIsVoiceExitCommand) and the host's own assistant stop. The hooked ASR
 * listener (p8/c$c on 1.0.6, q8/c$c on 1.0.7, tm0/d$c on 1.1.0) keeps its voice controller in field `a`;
 * the controller's void (String,boolean,boolean) entry is the official stop_assistant path, which the
 * listener itself calls with (null,false,false). It is named s through 1.0.36 and v on 1.1.0
 * (tm0/d.smali:4694 v(String,Z,Z)V -> AssistantController.stopWorkflow, "stop_assistant"; the 1.1.0
 * s(String,ExecResult,String,String,String,Map) at tm0/d.smali:3477 is a different entry, and the
 * synthetic w(Ltm0/d;ZLjava/lang/String;I)V at tm0/d.smali:860 calls v(null,false,false) at :872).
 * Any shape mismatch disables the feature instead of guessing. */
final class VoiceExit {
    interface Stopper{boolean stop();}
    private static final Set<String> PHRASES=new HashSet<>(Arrays.asList("退下吧","退下","关闭","没事了","关闭窗口","关闭对话","结束对话","退出对话","不用了","就这样吧"));
    private static final String TRIM="，。！？,.!?、：:";
    private VoiceExit(){}
    private static String trim(String s){int a=0,b=s.length();while(a<b&&(Character.isWhitespace(s.charAt(a))||TRIM.indexOf(s.charAt(a))>=0))a++;while(b>a&&(Character.isWhitespace(s.charAt(b-1))||TRIM.indexOf(s.charAt(b-1))>=0))b--;return s.substring(a,b);}
    /** Exact utterances only; chat or task content that merely contains a phrase never matches. */
    static boolean matches(String text){
        if(text==null||text.isEmpty()||text.length()>48)return false;
        String s=trim(text);if(s.startsWith("小雷小雷"))s=trim(s.substring(4));
        StringBuilder b=new StringBuilder();for(int i=0;i<s.length();i++)if(!Character.isWhitespace(s.charAt(i)))b.append(s.charAt(i));
        return PHRASES.contains(b.toString());
    }
    /** Null unless the listener has field `a` whose class declares exactly void stop(String,boolean,boolean). */
    static Stopper resolve(Object listener){
        if(listener==null)return null;
        try{Field f=listener.getClass().getDeclaredField("a");f.setAccessible(true);Object outer=f.get(listener);if(outer==null)return null;
            Method m=null;
            for(String name:stopNames()){
                try{Method candidate=outer.getClass().getDeclaredMethod(name,String.class,boolean.class,boolean.class);
                    if(candidate.getReturnType()==void.class){m=candidate;break;}}
                catch(NoSuchMethodException absent){}
            }
            if(m==null)return null;
            final Method stop=m;stop.setAccessible(true);
            return ()->{try{stop.invoke(outer,null,false,false);return true;}catch(Exception e){return false;}};
        }catch(Exception e){return null;}
    }
    /** The smali-verified stop entry for the running host. Without a resolvable host ABI (unit fixtures)
     * both verified names are tried, s first, still gated on the exact signature and void return. */
    private static String[] stopNames(){
        try{return "1.1.0".equals(HostAbi.get().version)?new String[]{"v"}:new String[]{"s"};}
        catch(Throwable noHostAbi){return new String[]{"s","v"};}
    }
    /** iOS voiceExited: after a successful stop, drop that session's remaining ASR, NLP and completion so a late
     * reply cannot reopen the page or be read aloud. A failed stop never gates; any other session clears the gate. */
    static final class Gate{
        private String session="";
        synchronized void exited(String sid,boolean stopped){if(stopped&&sid!=null&&!sid.isEmpty())session=sid;}
        synchronized boolean active(){return !session.isEmpty();}
        synchronized boolean blocks(String sid){if(sid==null||session.isEmpty())return false;if(sid.equals(session))return true;session="";return false;}
    }
}
