package com.turboio.addon;

import android.app.*;
import android.content.*;
import android.os.*;
import android.widget.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.*;

/** Official Android OTA with a passive, default-locked outgoing guard.
 * No firmware sender, no retry/resume entrypoint, no remote grant endpoint.
 */
public final class OfficialOtaBridge {
 private static final Handler MAIN=new Handler(Looper.getMainLooper());
 private static final Set<String> INTERACTIVE=new HashSet<>(Arrays.asList("APP_MARKET","MARS_STREAMING","MARS_PHOTO_TRANSFER","LOG_REPORT","VOICE_ASSISTANT","RECORDING_SERVICE","LAUNCHER","FILE_TRANSFER","AI_SUBTITLE","TELEPROMPTER","NOTIFICATION","SCHEDULE_TODO","PROACTIVE_AI","AI_WIDGET","NAVIGATION","FILE_TRANSFER_LAUNCHER"));
 private static boolean localBuild,recoveryOnly;
 private static final String JOURNAL="turboio_official_ota_guard_v1";
 private static OtaProfile profile=OtaProfile.OTA_ENTRY_CANDIDATE;
 private static String archiveStatus="尚未核验",directoryStatus="尚未核验";
 private static Map<Path,List<?>> armedDirectory;
 private static Boolean mode;private static Context app;private static SharedPreferences journal;
 private static OfficialOtaFeed feed;private static OfficialOtaGate gate;
 private static volatile boolean pending,armed,foreground;private static boolean checking,initialized;
 private static String savedCandidate="",savedProfile="",savedPeer="",lease="",lastExport="",firstReject="",versionEvidence="尚无回读";
 private static volatile String note="请选择实验固件，核验归档及原厂准备目录";
 private static OtaRecoveryGuard recovery;private static long epoch;
 private static final int[] tx=new int[256],rx=new int[256];private static int blocked;
 private static final ArrayDeque<String> trace=new ArrayDeque<>();
 private static final OfficialOtaPreflightPoll preflightPoll=new OfficialOtaPreflightPoll();
 private static void trace(String direction,OtaFrame f,long now){
  if(f.type!=1&&f.type!=2&&f.type!=3&&f.type!=4&&f.type!=11)return;
  Map<?,?> j=f.json instanceof Map?(Map<?,?>)f.json:Collections.emptyMap();Object result=j.get("Result");
  while(trace.size()>=32)trace.removeFirst();
  trace.addLast(now+" "+direction+" type="+f.type+" result="+(result instanceof Boolean?result:"none")+" "+gate.idleEvidence(now));
 }
 public static synchronized boolean enabled(){
  if(mode!=null)return mode;
  try{Object c=Class.forName("android.app.ActivityThread").getMethod("currentApplication").invoke(null);if(!(c instanceof Context))return true;detectMode((Context)c);}
  catch(Exception e){return true;}return mode;
 }
 private static void detectMode(Context context)throws IOException{
  String[] files=context.getAssets().list("turboio");
  if(files==null)throw new IOException("assets unavailable");
  List<String> markers=Arrays.asList(files);
  localBuild=markers.contains("official-ota-local-guard.txt")||markers.contains("official-ota-r2-guard.txt");
  if(localBuild)profile=markers.contains("official-ota-r2-guard.txt")?OtaProfile.CROWN2_R2_10715:OtaProfile.OTA_ENTRY_CANDIDATE;
  boolean dedicated=localBuild||markers.contains("official-ota-guarded.txt");
  recoveryOnly=!dedicated&&context.getSharedPreferences(JOURNAL,0).getBoolean("pending",false);
  mode=dedicated||recoveryOnly;
 }
 static boolean busy(){return armed||pending;}
 private static String hashPeer(String peer){return OtaPackage.hash("SHA-256",peer.getBytes(StandardCharsets.UTF_8));}
 static synchronized void init(Context c){
  if(initialized)return;
  if(mode==null)try{detectMode(c);}catch(Exception e){note="专用构建标记读取失败，升级保持锁定";return;}
  if(!mode)return;app=c.getApplicationContext();journal=app.getSharedPreferences(JOURNAL,0);
  pending=journal.getBoolean("pending",false);
  savedCandidate=journal.getString("candidate","");savedProfile=journal.getString("profile",null);savedPeer=journal.getString("peer","");
  // The first TAP1 host persisted this exact archive identity before journals included a token.
  if(pending&&savedProfile==null&&OtaProfile.TAP1.sha.equals(savedCandidate))savedProfile=OtaProfile.TAP1.token;
  if(localBuild){
   OtaProfile saved=OtaProfile.fromJournal(journal.getString("selectedSha",""),journal.getString("selectedToken",""));
   if(saved!=null&&saved.hasLocalArchive())profile=saved;
  }
  gate=newGate();initialized=true;
  if(pending)note="上轮升级结果待确认；请先回查同一副眼镜";
  if(!localBuild&&!recoveryOnly&&!OtaController.critical())try{feed=new OfficialOtaFeed(SystemClock::elapsedRealtime,()->enabled()&&!pending&&!OtaController.critical(),true,profile);feed.start(18794);}catch(Exception e){feed=null;note="来源启动失败；保持锁定";}
  ((Application)app).registerActivityLifecycleCallbacks(new Application.ActivityLifecycleCallbacks(){
   private boolean host(Activity a){return a.getClass().getName().equals("com.rayneo.venus.MainActivity");}
   public void onActivityResumed(Activity a){if(host(a))foreground=true;}
   public void onActivityStopped(Activity a){if(host(a)&&!a.isChangingConfigurations()&&foreground){foreground=false;cancel();}}
   public void onActivityCreated(Activity a,Bundle b){}public void onActivityStarted(Activity a){}public void onActivityPaused(Activity a){if(localBuild&&host(a)){foreground=false;cancel();}}public void onActivitySaveInstanceState(Activity a,Bundle b){}public void onActivityDestroyed(Activity a){}
  });
  MAIN.post(ticker);
 }
 private static OfficialOtaGate newGate(){
  OtaProfile history=pendingProfile();
  OtaProfile target=history==null?profile:history;
  return new OfficialOtaGate(peerHash->{
   if(!journal.edit().putBoolean("pending",true).putString("peer",peerHash).putString("candidate",target.sha).putString("profile",target.token).putString("phase","START_INTENT").commit())return false;
   savedPeer=peerHash;savedCandidate=target.sha;savedProfile=target.token;pending=true;note="原厂更新器已开始；等待同一副眼镜的安装结果";return true;
  },target);
 }
 private static OtaProfile pendingProfile(){return pending?OtaProfile.fromJournal(savedCandidate,savedProfile):null;}
 private static String resultIdentity(){OtaProfile p=pendingProfile();return pending?(p==null?"未知历史候选（保护保留）":p.name):profile.name;}
 static synchronized boolean selectCandidate(OtaProfile next){
  if(!localBuild||!initialized||next==null||!next.hasLocalArchive()||checking||pending||armed)return false;
  if(!journal.edit().putString("selectedSha",next.sha).putString("selectedToken",next.token).commit()){
   note="候选选择保存失败";return false;
  }
  if(profile!=next){
   closeLocalSource();
   profile=next;epoch++;gate=newGate();armedDirectory=null;preflightPoll.reset();
   archiveStatus="尚未核验";directoryStatus="尚未核验";versionEvidence="尚无回读";firstReject="";
   Arrays.fill(tx,0);Arrays.fill(rx,0);blocked=0;trace.clear();
   note="已选择 "+next.token+"，请核验该候选的归档";
  }
  return true;
 }
 private static synchronized void bindCurrent(String peer,long now){
  if(gate==null||peer==null||peer.isEmpty())return;
  if(pending&&gate.peer().isEmpty()&&hashPeer(peer).equals(savedPeer)){gate.restore(peer,now);recovery=new OtaRecoveryGuard(peer,now,false);}
  else if(!pending&&!gate.active()&&!peer.equals(gate.peer()))gate.bind(peer);
 }
 private static void settle(){
  if(gate==null)return;armed=gate.phase()==OfficialOtaGate.Phase.ARMED;
  if(!armed)armedDirectory=null;
  if(!gate.active()&&!checking){NativeTransfer.releaseMessages(lease);lease="";OtaService.finish();}
  if(pending&&(gate.phase()==OfficialOtaGate.Phase.INSTALLING||gate.phase()==OfficialOtaGate.Phase.UNKNOWN)){
   if(recovery==null)recovery=new OtaRecoveryGuard(gate.peer(),SystemClock.elapsedRealtime(),false);
   // Diagnostic failure never clears the durable START_INTENT fence.
   journal.edit().putString("phase",gate.phase().name()).apply();
  }
 }
 private static final Runnable ticker=new Runnable(){public void run(){synchronized(OfficialOtaBridge.class){
  if(recoveryOnly&&!pending)return;
  if(localBuild&&feed!=null&&!checking&&!feed.armed())closeLocalSource();
  String peer=NativeTransfer.otaConnection();long now=SystemClock.elapsedRealtime();bindCurrent(peer,now);if(gate!=null)gate.tick(peer,now);if(recovery!=null)recovery.observe(peer,now);settle();exportStatus();
  if(gate!=null){for(int type:preflightPoll.due(gate.phase()==OfficialOtaGate.Phase.ARMED&&gate.peer().equals(peer),foreground,now,t->gate.queryPending(t,now))){
   try{sendReadOnly(peer,type);}catch(Exception e){gate.fail("armed read-only refresh failed");settle();break;}
  }}
 }MAIN.postDelayed(this,1000);}};
 /** null means this profile is not installed. Every active-profile decision is final. */
 public static synchronized Boolean allowQueue(Object message){
  if(!enabled())return null;if(!initialized||gate==null)return false;
  try{
   Object biz=NavReflect.field(message,"c");if(!(biz instanceof Enum))return false;String name=((Enum<?>)biz).name();
   if(!"MARS_FOTA".equals(name))return !busy()||!INTERACTIVE.contains(name);
   String current=NativeTransfer.otaConnection();Object destination=NavReflect.field(message,"b"),payload=NavReflect.field(message,"e");
   if(!(destination instanceof String)||!destination.equals(current)||!(payload instanceof byte[]))throw new IllegalArgumentException();
   long now=SystemClock.elapsedRealtime();bindCurrent(current,now);
   byte[] frame=((byte[])payload).clone();OtaFrame decoded=OtaFrame.decode(frame);int type=decoded.type;tx[type]++;
   // Detach vendor-owned input array before validation and queue submission.
   java.lang.reflect.Field field=message.getClass().getDeclaredField("e");field.setAccessible(true);field.set(message,frame);
   trace("out",decoded,now);
   String before=gate.phase()+" "+gate.preflight(now)+" "+gate.idleEvidence(now)+" 前台="+foreground+" 服务="+OtaService.alive();
   if(type==4&&gate.phase()==OfficialOtaGate.Phase.ARMED){
    try{checkArmedDirectory(armedDirectory,profile);}catch(Exception e){
     directoryStatus=directoryProblem(e,profile);gate.fail(directoryStatus);blocked++;note="原厂开始指令已拦截："+directoryStatus;settle();return false;
    }
   }
   boolean allowed=!OtaController.critical()&&gate.outbound(current,frame,now,foreground,OtaService.alive());
   if(!allowed){blocked++;note="发送被保护拦截："+gate.error();if(firstReject.isEmpty()){
    Object modeValue=decoded.json instanceof Map?((Map<?,?>)decoded.json).get("Mode"):null;
    firstReject="首次拦截 type="+type+" Mode="+(modeValue instanceof Number?modeValue:"非数值")+" 字段数="+(decoded.json instanceof Map?((Map<?,?>)decoded.json).size():-1)+" 二进制="+decoded.binary.length+" "+before+" 原因="+gate.error();
   }}
   settle();return allowed;
  }catch(Exception e){blocked++;gate.fail("SDK message shape/peer invalid");settle();return false;}
 }
 public static synchronized boolean allowFile(){return !enabled()||initialized&&!busy()&&!OtaController.critical();}
 /** Synchronous observation precedes Flutter scheduling; never swallows events. */
 public static synchronized void observe(String kind,Map<?,?> data){
  if(!enabled()||!initialized||data==null)return;
  try{
   if("messageReceived".equals(kind)){
    Object raw=data.get("message");if(!(raw instanceof Map))return;Map<?,?> m=(Map<?,?>)raw;if(HostBusiness.id(m.get("businessId"))!=9)return;
    Object p=m.get("deviceId"),b=m.get("payload");String current=NativeTransfer.otaConnection();
    if(!(p instanceof String)||!p.equals(current)||!(b instanceof byte[])||((byte[])b).length>8192)return;
    long now=SystemClock.elapsedRealtime();bindCurrent(current,now);byte[] bytes=((byte[])b).clone();OtaFrame decoded=OtaFrame.decode(bytes);rx[decoded.type]++;if(decoded.type==1&&decoded.binary.length==0&&decoded.json instanceof Map){
      Map<?,?> reply=(Map<?,?>)decoded.json;
      OtaProfile expected=pending?pendingProfile():profile;
      versionEvidence=expected!=null&&expected.version.equals(reply.get("OsVersion"))?"OsVersion="+expected.version:"OsVersion 与候选不匹配";
     }gate.inbound(current,bytes,now);trace("in",decoded,now);settle();
   }
  }catch(Exception e){if(gate!=null){gate.fail("invalid official incoming event");settle();}}
 }
 static synchronized void serviceLost(){if(enabled()&&gate!=null&&gate.active()){gate.fail("foreground service lost");settle();}}
 static synchronized void cancel(){
  // A completed download window can outlive the plugin page. An unfinished attempt cannot publish later.
  if(checking)closeLocalSource();
  epoch++;checking=false;
  if(gate!=null&&!pending){gate.revoke();armed=false;settle();note="未使用授权已撤销";}
 }
 private static void closeLocalSource(){
  if(localBuild&&feed!=null){
   try{feed.close();}catch(IOException ignored){}finally{feed=null;}
  }
 }
 private static synchronized void revokeSourceAndGrant(){
  cancel();
  if(localBuild)closeLocalSource();else if(feed!=null)feed.disarm();
 }
 private static Path dataRoot()throws IOException{
  try{return new File(app.getApplicationInfo().dataDir).getCanonicalFile().toPath();}
  catch(Exception e){throw new OtaPackage.DiagnosticFailure("ROOT_RESOLVE",e);}
 }
 private static Path preparedRelative(Path root,OtaProfile candidate)throws IOException{
  Path found=null;
  for(String base:new String[]{"files/ota","app_flutter/ota"}){
   Path relative=root.getFileSystem().getPath(base,candidate.directory);
   if(Files.notExists(root.resolve(relative),LinkOption.NOFOLLOW_LINKS))continue;
   if(found!=null)throw new IOException("ambiguous directory");
   found=relative;
  }
  if(found==null)throw new IOException("not prepared");
  return found;
 }
 private static OtaPackage freeze(OtaProfile candidate)throws IOException{
  Path root=dataRoot(),relative=preparedRelative(root,candidate);
  try{return OtaPackage.freezePreparedDirectory(root,relative,candidate);}
  catch(Exception e){throw new OtaPackage.DiagnosticFailure("SNAPSHOT",e);}
 }
 // The vendor may replace its preparation after the full background inspection.
 // At Mode 2, compare directory metadata with the second verified snapshot.
 private static Map<Path,List<?>> preparedIdentity(OtaProfile candidate)throws IOException{
  Path root=dataRoot(),directory=root.resolve(preparedRelative(root,candidate));
  Map<Path,List<?>> entries=new HashMap<>();
  recordIdentity(entries,directory);
  int memberCount=candidate.pins().length;
  try(DirectoryStream<Path> files=Files.newDirectoryStream(directory)){
   for(Path file:files){
    if(entries.size()>memberCount)throw new IOException("unexpected member");
    recordIdentity(entries,file);
   }
  }
  return entries;
 }
 private static void recordIdentity(Map<Path,List<?>> entries,Path path)throws IOException{
  BasicFileAttributes a=Files.readAttributes(path,BasicFileAttributes.class,LinkOption.NOFOLLOW_LINKS);
  entries.put(path,Arrays.asList(a.fileKey(),a.creationTime(),a.lastModifiedTime(),a.size(),a.isDirectory(),a.isRegularFile()));
 }
 private static void checkArmedDirectory(Map<Path,List<?>> expected,OtaProfile candidate)throws IOException{
  if(expected==null||!expected.equals(preparedIdentity(candidate)))throw new IOException("directory replaced/changed");
 }
 private static String directoryProblem(Exception failure,OtaProfile candidate){
  String code=OtaPackage.safeFailure(failure),member=OtaPackage.failedMember(failure);
  String detail="（"+code+"）";
  if(code.endsWith("PREPARED_NOT_FOUND"))return "未准备，原厂更新器尚未生成 "+candidate.directory+detail;
  if(code.endsWith("PREPARED_AMBIGUOUS"))return "发现两个厂商安装目录，无法确定本次更新使用哪一个"+detail;
  if(code.endsWith("DIRECTORY_CHANGED"))return "安装目录已变化，请重新进行只读预检"+detail;
  String file=member.isEmpty()?"安装目录中的文件":"安装文件 "+member;
  if(code.endsWith("MEMBER_HASH_MISMATCH"))return file+" 的内容摘要（SHA-256）与已审核的 "+candidate.token+" 不一致"+detail;
  if(code.endsWith("MEMBER_READ_CHANGED"))return file+" 在读取期间发生变化，请等目录准备完成后重新核验"+detail;
  if(code.endsWith("MEMBER_TYPE_OR_SIZE"))return file+" 的类型或大小与已审核的 "+candidate.token+" 不一致"+detail;
  if(code.endsWith("MEMBER_MISSING"))return (member.isEmpty()?"安装目录缺少清单中的文件":"安装目录缺少 "+member)+detail;
  if(code.endsWith("MEMBER_EXTRA"))return "安装目录含有清单以外的文件"+detail;
  return (member.isEmpty()?"无法核验安装目录":"无法核验安装文件 "+member)+detail;
 }
 private static Path firmwareDirectory()throws IOException{
  File dir=app.getExternalFilesDir("firmware");
  if(dir==null)throw new IOException("firmware storage unavailable");
  return dir.toPath();
 }
 private enum Check { ARCHIVE, PREFLIGHT, PREPARE, UPGRADE }
 private static OfficialOtaFeed openSource(OtaProfile candidate)throws IOException{
  if(!localBuild){
   if(feed==null)throw new IOException("download source unavailable");
   feed.disarm();
   return feed;
  }
  closeLocalSource();
  OfficialOtaFeed source=OfficialOtaFeed.localArchive(SystemClock::elapsedRealtime,()->!pending&&!OtaController.critical(),candidate);
  source.start(0);
  feed=source;
  return source;
 }
 private static final class Inspection {
  final OtaProfile candidate;
  boolean directoryVerified;
  Map<Path,List<?>> identity;
  String archiveError="",directoryError="";

  Inspection(OtaProfile candidate,byte[] selected,OfficialOtaFeed source,Check check){
   this.candidate=candidate;
   try{
    if(source!=null)source.arm(readFixedArchive(app,candidate));
    else if(selected!=null)Crown2Release.saveVerified(selected,firmwareDirectory(),candidate);
    else OtaPackage.verify(readFixedArchive(app,candidate),candidate);
   }catch(FileNotFoundException|NoSuchFileException e){archiveError="未找到 "+candidate.token+" 归档，请先导入原样 ZIP";}
   catch(Exception e){archiveError=candidate.token+" 归档读取、校验或准备失败";}
   if(!archiveError.isEmpty()||check==Check.PREPARE)return;
   try{
    if(check==Check.UPGRADE)identity=preparedIdentity(candidate);
    freeze(candidate);
    directoryVerified=true;
   }catch(Exception e){directoryError=directoryProblem(e,candidate);}
  }

  void report(){
   archiveStatus=archiveError.isEmpty()?"已核验 "+candidate.token+" 原样 ZIP 和 "+(candidate.pins().length-1)+" 个载荷":archiveError;
   if(!directoryError.isEmpty())directoryStatus=directoryError;
   else if(directoryVerified)directoryStatus="已核验 "+candidate.token+" 全部 "+candidate.pins().length+" 个成员";
   else directoryStatus=archiveError.isEmpty()?"本次仅准备下载":"等待归档校验";
  }
 }

 private static boolean hostBusy(){return OtaController.busy()||DisplayBridge.active()||HdCast.active()||TodoRuntime.busy();}
 private static void inspect(){beginCheck(profile,null,Check.PREFLIGHT,NativeTransfer.otaConnection());}
 private static synchronized void oneClickPrepareInspectAndAuthorize(Activity activity,OtaProfile candidate,String peer){
  if(activity.isFinishing())return;
  if(candidate!=profile||!Objects.equals(peer,NativeTransfer.otaConnection())){
   note="候选或眼镜连接已变化，请重新确认";return;
  }
  boolean grantEligible=peer!=null&&!peer.isEmpty()&&candidate.supportsDeviceAuthorization();
  beginCheck(candidate,null,grantEligible?Check.UPGRADE:Check.PREPARE,peer);
 }

 private static synchronized void beginCheck(OtaProfile candidate,byte[] selected,Check check,String peer){
  if(!initialized||recoveryOnly||!OfficialOtaAuthorization.allowed(profile==candidate,pending,armed,checking,foreground,hostBusy())){
   note="请先结束当前操作或核对上轮升级结果";return;
  }
  final OfficialOtaFeed source;
  try{
   source=(check==Check.PREPARE||check==Check.UPGRADE)?openSource(candidate):null;
  }catch(IOException e){note="本机下载源未能启动，请重新准备";return;}
  final long generation=++epoch;
  checking=true;archiveStatus="正在核验";directoryStatus="等待归档校验";
  note="正在核验 "+candidate.token+" 的固定归档";
  new Thread(()->{
   Inspection checked=new Inspection(candidate,selected,source,check);
   MAIN.post(()->afterInspection(generation,peer,checked,check));
  },"CheaterIO-ota-inspect").start();
 }

 private static void finishCheck(String message){checking=false;note=message;settle();}
 private static boolean sameForegroundPeer(String peer){
  return foreground&&!pending&&!armed&&!hostBusy()&&peer!=null&&!peer.isEmpty()&&peer.equals(NativeTransfer.otaConnection());
 }
 private static synchronized void afterInspection(long generation,String peer,Inspection checked,Check check){
  if(generation!=epoch)return;
  checked.report();
  if(!checked.archiveError.isEmpty()){finishCheck(checked.archiveError);return;}
  if(check==Check.PREPARE){
   String next=checked.candidate.supportsDeviceAuthorization()?"安装前请连接目标眼镜并重新确认":"该候选尚无已登记的设备回读依据";
   finishCheck(checked.candidate.token+" 已开放本机下载（15 分钟）。"+next+"。授权为 0。");return;
  }
  boolean grant=check==Check.UPGRADE;
  if(!checked.directoryError.isEmpty()){
   finishCheck((grant?"本机归档已备妥。":"")+checked.directoryError);return;
  }
  if(check==Check.ARCHIVE){finishCheck(checked.candidate.token+" 归档和原厂安装目录均已核验");return;}
  if(!sameForegroundPeer(peer)){finishCheck("归档及目录已核验，请在前台连接唯一一副空闲眼镜");return;}
  try{
   gate.bind(peer); // Only replies solicited for this attempt count towards its grant.
   if(grant)app.startForegroundService(new Intent(app,OtaService.class));
   sendReadOnly(peer,1);sendReadOnly(peer,2);sendReadOnly(peer,11);
  }catch(Exception e){finishCheck("设备查询或前台服务启动失败，授权为 0");return;}
  if(!grant){finishCheck("已查询同一眼镜的版本、电量及空闲状态，授权为 0");return;}
  note="正在等待 "+checked.candidate.token+" 对应眼镜的版本、电量和空闲回执";
  awaitGrant(generation,peer,checked,SystemClock.elapsedRealtime()+10000L);
 }
 private static synchronized void awaitGrant(long generation,String peer,Inspection checked,long deadline){
  if(generation!=epoch)return;
  if(checked.candidate!=profile||!sameForegroundPeer(peer)){finishCheck("候选、连接或前台状态已变化，请重新核验");return;}
  long now=SystemClock.elapsedRealtime();
  if(now>=deadline){finishCheck("预检等候超时 · "+gate.preflight(now)+" · 前台服务="+OtaService.alive());return;}
  if(!gate.readyToArm(now)||!OtaService.alive()){
   MAIN.postDelayed(()->awaitGrant(generation,peer,checked,deadline),250);return;
  }
  note="预检通过，正在重新核验原厂安装目录";
  new Thread(()->{
   OtaPackage verified=null;
   String error="";
   try{
    checkArmedDirectory(checked.identity,checked.candidate);
    verified=freeze(checked.candidate);
    checkArmedDirectory(checked.identity,checked.candidate);
   }catch(Exception e){error=directoryProblem(e,checked.candidate);}
   final OtaPackage snapshot=verified;
   final String failure=error;
   MAIN.post(()->finishAuthorization(generation,peer,checked,snapshot,failure));
  },"CheaterIO-ota-authorize").start();
 }
 private static synchronized void finishAuthorization(long generation,String peer,Inspection checked,OtaPackage snapshot,String failure){
  if(generation!=epoch)return;
  if(!failure.isEmpty()){directoryStatus=failure;finishCheck(failure);return;}
  long now=SystemClock.elapsedRealtime();
  if(checked.candidate!=profile||!sameForegroundPeer(peer)||!gate.readyToArm(now)||!OtaService.alive()){
   finishCheck("设备或预检条件已变化，请重新核验");return;
  }
  String owner="official-ota-"+UUID.randomUUID();
  if(!NativeTransfer.acquireMessages(owner)){finishCheck("其他传输正在使用设备，授权为 0");return;}
  lease=owner;
  try{
   gate.arm(snapshot,peer,checked.candidate.token,now);armedDirectory=checked.identity;
   finishCheck("已授权一次 "+checked.candidate.token+"（15 分钟）。等待原厂软件更新页发起安装。");
  }catch(IllegalStateException e){gate.revoke();finishCheck("设备或候选条件已变化，授权为 0");}
 }
 static synchronized String status(){
  String local="\n本机 ZIP："+archiveStatus+"\n原厂安装目录："+directoryStatus;
  String source=feed==null?"":"\n"+feed.status();
  long now=SystemClock.elapsedRealtime();
  boolean afterInstall=gate!=null&&(gate.phase()==OfficialOtaGate.Phase.INSTALLING||gate.phase()==OfficialOtaGate.Phase.UNKNOWN);
  String evidence=gate==null?"":afterInstall?(gate.freshBoot(now)?"刷后启动及空闲回执有效（60 秒）":"请发起只读回查，刷后启动及空闲回执须在 60 秒内"):
   gate.preflight(now)+" · 预检有效期2分钟";
  String counts=firstReject.isEmpty()?"":"\n"+firstReject;for(int i=1;i<tx.length;i++)if(tx[i]+rx[i]>0)counts+="\ntype"+i+" 出="+tx[i]+" 入="+rx[i];
  return "Android 实验固件升级\n"+note+"\n候选："+profile.name+local+"\n结果记录："+resultIdentity()+"\n授权："+(armed?"1":"0")+" · 结果保护："+(pending?"待核对":"未开始")+"\n"+(gate==null?"未就绪":"阶段："+gate.phase()+"\n"+evidence+"\n通过内容校验 "+gate.chunks()+" 片 · AP 覆盖 "+gate.covered()+" / "+(pending?(pendingProfile()==null?"未知":String.valueOf(pendingProfile().apSize)):String.valueOf(profile.apSize))+"\n"+gate.error())+"\n版本回读证据："+versionEvidence+"\n拦截："+blocked+counts+source+"\n"+(recovery==null?"":recovery.status(now));
 }
 private static void exportStatus(){try{String text=status()+"\n只读时序（最后32条，不含设备身份/固件正文）\n"+String.join("\n",trace);if(text.equals(lastExport))return;File root=app.getExternalFilesDir(null);if(root==null)return;File tmp=new File(root,"official-ota-guard-status.tmp"),dest=new File(root,"official-ota-guard-status.txt");try(FileOutputStream out=new FileOutputStream(tmp)){out.write(text.getBytes(StandardCharsets.UTF_8));out.getFD().sync();}if(tmp.renameTo(dest))lastExport=text;}catch(Exception ignored){}}
 private static byte[] readFixedArchive(Context c,OtaProfile candidate)throws IOException{
  File[] directories={c.getExternalFilesDir("firmware"),Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)};
  Set<String> names=new LinkedHashSet<>(Arrays.asList(candidate.archiveFileName(),candidate.token+".zip",candidate.archiveAlias()));
  IOException failure=null;
  for(File directory:directories){
   if(directory==null)continue;
   for(String name:names){
    if(name==null)continue;
    File zip=new File(directory,name);
    if(!zip.isFile()||!zip.canRead())continue;
    if(zip.length()!=candidate.zipSize){
     failure=new IOException("archive size differs from selected candidate");
     continue;
    }
    try(DataInputStream input=new DataInputStream(new BufferedInputStream(new FileInputStream(zip)))){
     byte[] bytes=new byte[candidate.zipSize];
     input.readFully(bytes);
     if(input.read()!=-1||!candidate.sha.equals(OtaPackage.hash("SHA-256",bytes)))throw new IOException("archive content differs from selected candidate");
     return bytes;
    }catch(IOException e){failure=e;}
   }
  }
  if(failure!=null)throw failure;
  throw new FileNotFoundException(candidate.archiveFileName());
 }
 private static synchronized void showArchiveUrl(Activity a){
  String url=localBuild&&foreground&&feed!=null?feed.archiveUrl():"";
  if(url.isEmpty()){EditorialUI.notice(a,"请先准备本机下载");return;}
  EditorialUI.confirm(a,"本机下载地址",url+"\n\n点确认复制地址。",()->{
   synchronized(OfficialOtaBridge.class){
    if(!foreground||feed==null||!url.equals(feed.archiveUrl())){EditorialUI.notice(a,"地址已失效，请重新准备");return;}
    ClipboardManager clipboard=(ClipboardManager)a.getSystemService(Context.CLIPBOARD_SERVICE);
    if(clipboard!=null)clipboard.setPrimaryClip(ClipData.newPlainText("本机固件下载",url));
   }
  });
 }
 private static void chooseCandidate(Activity a){
  OtaProfile[] candidates=OtaProfile.localArchiveCandidates();String[] labels=new String[candidates.length];int current=-1;
  for(int i=0;i<candidates.length;i++){labels[i]=candidates[i].name;if(candidates[i]==profile)current=i;}
  new AlertDialog.Builder(a).setTitle("选择实验固件").setSingleChoiceItems(labels,current,(dialog,index)->{
   dialog.dismiss();if(!selectCandidate(candidates[index]))EditorialUI.notice(a,"请先结束当前操作或核对上轮结果，再切换候选");
  }).setNegativeButton("取消",null).show();
 }
 private static synchronized void selectArchive(Activity a){
  if(checking||pending||armed||!foreground){EditorialUI.notice(a,"当前升级操作未结束");return;}
  OtaProfile candidate=profile;archiveStatus="等待选择";directoryStatus="等待归档校验";
  DocumentPicker.pick(a,candidate.zipSize,bytes->beginCheck(candidate,bytes,Check.ARCHIVE,null));
 }
 static void show(Activity a){
  init(a);if(!initialized){EditorialUI.notice(a,note);return;}
  foreground=true;EditorialUI.Screen s=new EditorialUI.Screen(a,"实验固件升级");
  if(!recoveryOnly){
   if(localBuild)EditorialUI.button(a,s.body,"选择实验固件",false,()->chooseCandidate(a));
   EditorialUI.button(a,s.body,"导入所选候选的 ZIP",false,()->selectArchive(a));
   if(localBuild){
    EditorialUI.button(a,s.body,"仅准备本机下载（15 分钟）",false,()->beginCheck(profile,null,Check.PREPARE,null));
    EditorialUI.button(a,s.body,"查看本机下载地址",false,()->showArchiveUrl(a));
   }
   EditorialUI.button(a,s.body,"核验本机 ZIP 和原厂目录",false,()->beginCheck(profile,null,Check.ARCHIVE,null));
   EditorialUI.button(a,s.body,"只读预检（含眼镜状态）",false,OfficialOtaBridge::inspect);
   EditorialUI.button(a,s.body,"一键核验并授权升级",true,()->{
    OtaProfile candidate=profile;String peer=NativeTransfer.otaConnection();
    boolean canGrant=peer!=null&&!peer.isEmpty()&&candidate.supportsDeviceAuthorization();
    String prompt=canGrant?"先提供所选完整归档；原厂安装目录和当前这副眼镜的回执均匹配后授权一次。":"本次只准备本机下载，眼镜安装授权为 0。";
    EditorialUI.confirm(a,(canGrant?"准备并授权 ":"准备下载 ")+candidate.token+"？",prompt,
     ()->oneClickPrepareInspectAndAuthorize(a,candidate,peer));
   });
   EditorialUI.button(a,s.body,"关闭下载并撤销未使用授权",false,OfficialOtaBridge::revokeSourceAndGrant);
  }
  TextView label=EditorialUI.text(a,status(),14,EditorialUI.LIME);s.body.addView(label);
  EditorialUI.button(a,s.body,"返回原厂 App",false,()->s.dialog.dismiss());
  s.body.addView(EditorialUI.text(a,"在眼镜设置的关于本机中查看原厂软件更新页。只有该页发起安装才会开始传输。更新结束后，等同一副眼镜自然重启再核对结果。",13,EditorialUI.MUTED));
  EditorialUI.button(a,s.body,"已自然回首页：允许只读回查",false,()->EditorialUI.confirm(a,"确认升级已结束并回到首页？","若眼镜仍在更新、黑屏或结果不明，请不要确认。不重置、不重刷；只查询同一眼镜。",OfficialOtaBridge::readback));
  EditorialUI.button(a,s.body,"已检查结果对应的菜单与功能：解除结果保护",false,()->EditorialUI.confirm(a,"已核对同一眼镜 "+resultIdentity()+" 菜单与功能？","必须先有新的启动校验和空闲回执。版本号相同不等于测试 AP 刷入成功。这里只解除保护，不重试。",OfficialOtaBridge::release));
  Runnable refresh=new Runnable(){public void run(){if(!s.dialog.isShowing())return;label.setText(status());MAIN.postDelayed(this,500);}};MAIN.post(refresh);s.dialog.setOnDismissListener(d->MAIN.removeCallbacks(refresh));
 }
 private static synchronized void readback(){
  String peer=NativeTransfer.otaConnection();long now=SystemClock.elapsedRealtime();
  if(!pending||recovery==null||!recovery.confirmHome("已回首页",peer,now)||!recovery.allowed(peer,now)){note="等待最短保护时间及同一眼镜稳定连接；没有查询";return;}
  try{sendReadOnly(peer,1);sendReadOnly(peer,11);note="已提交只读回查；仍需眼镜回执和人工镜片确认";}catch(Exception e){note="只读回查提交失败，保护保留";}
 }
 private static void sendReadOnly(String peer,int type)throws Exception{
  if(type!=1&&type!=2&&type!=11)throw new IllegalArgumentException("not read only");
  Object manager=NavReflect.field(NavReflect.type(HostAbi.manager()),"h"),biz=NavReflect.call(NavReflect.type(HostAbi.business()),"valueOf","MARS_FOTA"),priority=NavReflect.call(NavReflect.type(HostAbi.priority()),"valueOf","NORMAL");
  Object message=NavReflect.make(HostAbi.message(),OtaFrame.encode(type,null,null),UUID.randomUUID().toString(),peer,biz,null,priority,false,false,null,null);
  Object callback=NavReflect.proxy("kotlin.jvm.functions.Function2",(name,args)->{});NavReflect.call(manager,HostAbi.send(),message,callback);
 }
 private static synchronized void release(){
  String peer=NativeTransfer.otaConnection();long now=SystemClock.elapsedRealtime();
  if(!pending||pendingProfile()==null||recovery==null||!recovery.allowed(peer,now)||!gate.freshBoot(now)||!hashPeer(peer).equals(savedPeer)){note="缺少同一眼镜新回读或人工确认；保持结果保护";return;}
  if(!journal.edit().putBoolean("pending",false).putString("phase","USER_INSPECTED_"+pendingProfile().token).commit()){note="记录写入失败，保持保护";return;}
  pending=false;armed=false;recovery=null;
  if(recoveryOnly){gate=null;mode=false;}else{gate=newGate();gate.bind(peer);}
  NativeTransfer.releaseMessages(lease);lease="";OtaService.finish();note="人工验收已记录；授权为0";
 }
}
