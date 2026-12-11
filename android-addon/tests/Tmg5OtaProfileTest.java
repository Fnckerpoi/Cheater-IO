package com.turboio.addon;

import java.io.IOException;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.zip.ZipFile;
import java.util.Arrays;
import java.util.Collections;
import java.util.Map;

/** The new widgets_v2 iteration keeps the TMG4 identities immutable. */
public final class Tmg5OtaProfileTest {
 public static void main(String[] args)throws Exception{
  OtaProfile profile=OtaProfile.TMG5_10611;
  if(!"TMG5-10611".equals(profile.token)||!"Strix OS 1.0.6.11".equals(profile.version))throw new AssertionError("TMG5 product identity");
  if(profile==OtaProfile.TMG4_3_10611||profile.sha.equals(OtaProfile.TMG4_3_10611.sha)||profile.token.equals(OtaProfile.TMG4_3_10611.token))throw new AssertionError("TMG4.3 identity relabeled");
  if(OtaProfile.fromJournal(OtaProfile.TMG4_3_10611.sha,OtaProfile.TMG4_3_10611.token)!=OtaProfile.TMG4_3_10611||OtaProfile.fromJournal(profile.sha,profile.token)!=profile)throw new AssertionError("journal identity");
  if(!OtaProfile.TMG4_3_10611.directory.equals(profile.directory))throw new AssertionError("source preparation layout changed unexpectedly");
  byte[] archive=Files.readAllBytes(Paths.get(args[0]));
  OtaPackage verified=OtaPackage.verify(archive,profile);
  if(verified.profile!=profile||verified.size("nuttx_ap.bin")!=profile.apSize||profile.pins().length!=17)throw new AssertionError("TMG5 artifact identity");
  try{OtaPackage.verify(archive,OtaProfile.TMG4_3_10611);throw new AssertionError("TMG4.3 profile accepted TMG5 artifact");}catch(IOException expected){}
  check(OtaProfile.forOfficialHost("1.0.20")==profile,"309 candidate");
  check(OtaProfile.forOfficialHost("1.0.5")==OtaProfile.TAP1,"201 candidate");
  verifyFeed(profile,archive);
  OtaPackage prepared=freezePrepared(profile,Paths.get(args[0]));
  check(Arrays.equals(BoundedJson.canonical(verified.manifest()),BoundedJson.canonical(prepared.manifest())),"prepared manifest");
  verifyInstall(profile,prepared);
  System.out.println("TMG5 archive, official discovery, prepared directory, guarded transfer and readback passed");
 }

 private static OtaPackage freezePrepared(OtaProfile profile,Path archive)throws Exception{
  Path root=Files.createTempDirectory("tmg5-prepared-").toRealPath();
  Path relative=Paths.get("app_flutter","ota",profile.directory);
  Path directory=Files.createDirectories(root.resolve(relative));
  try(ZipFile zip=new ZipFile(archive.toFile())){
   for(String pin:profile.pins()){
    String name=pin.split(" ")[0];
    try(java.io.InputStream member=zip.getInputStream(zip.getEntry(name))){
     Files.copy(member,directory.resolve(name));
    }
   }
   OtaPackage prepared=OtaPackage.freezePreparedDirectory(root,relative,profile);
   Path manifest=directory.resolve("OtaFileInfo.json");
   byte[] changed=Files.readAllBytes(manifest);
   changed[0]^=1;
   Files.write(manifest,changed);
   try{
    OtaPackage.freezePreparedDirectory(root,relative,profile);
    throw new AssertionError("changed official manifest accepted");
   }catch(IOException expected){}
   return prepared;
  }finally{
   for(String pin:profile.pins())Files.deleteIfExists(directory.resolve(pin.split(" ")[0]));
   for(Path path=directory;!path.equals(root);path=path.getParent())Files.delete(path);
   Files.delete(root);
  }
 }

 private static void verifyFeed(OtaProfile profile,byte[] archive)throws Exception{
  try(OfficialOtaFeed feed=new OfficialOtaFeed(()->1000L,()->true,true,profile)){
   int port=feed.start(0);
   feed.arm(archive);
   String query=OfficialOtaFeed.PATHS[1]+"?packageType=firmware&packageName=strix+OS&glassesType=S3&deviceType=android&versionCode=";
   String host=" HTTP/1.1\r\nHost: 127.0.0.1:"+port+"\r\n";
   OfficialOtaFeed.Reply older=feed.reply("GET "+query+"01.00.04.0012"+host+"\r\n");
   check(older.code==200&&BoundedJson.map(BoundedJson.read(older.body)).get("data")==null,"10412 must not discover 10611 candidate");
   OfficialOtaFeed.Reply reply=feed.reply("GET "+query+"01.00.06.0011"+host+"\r\n");
   Map<String,Object> meta=BoundedJson.map(BoundedJson.map(BoundedJson.read(reply.body)).get("data"));
   check(reply.code==200&&"0100060011".equals(meta.get("versionName"))&&((Number)meta.get("versionCode")).intValue()==100060011,"10611 metadata");
   URI url=new URI((String)meta.get("downloadUrl"));
   check(url.getPath().endsWith("/Strix_OS_1.0.6.11.zip"),"prepared directory name");
   check(Arrays.equals(feed.reply("GET "+url.getPath()+host+"\r\n").body,archive),"download bytes");
   OfficialOtaFeed.Reply range=feed.reply("GET "+url.getPath()+host+"Range: bytes=100-612\r\n\r\n");
   check(range.code==206&&Arrays.equals(range.body,Arrays.copyOfRange(archive,100,613)),"range bytes");
  }
 }

 private static void verifyInstall(OtaProfile profile,OtaPackage candidate){
  int[] starts={0};
  OfficialOtaGate gate=new OfficialOtaGate(peer->{starts[0]++;return true;},profile);
  gate.bind("glasses");
  query(gate,1,null,version(OtaProfile.TAP1.version),1000);
  query(gate,2,null,OtaFrame.object("BatteryLevel",80),1002);
  query(gate,11,null,OtaFrame.object("Result",true),1004);
  check(!gate.readyToArm(1006),"10412 must not authorize 10611");
  query(gate,1,null,version(profile.version),1006);
  check(gate.readyToArm(1008),"10611 read-only checks");
  gate.arm(candidate,"glasses",profile.token,1008);
  check(starts[0]==0&&gate.phase()==OfficialOtaGate.Phase.ARMED,"arming stays separate from start");
  query(gate,3,OtaFrame.object("OtaSize",profile.zipSize),OtaFrame.object("Result",true),1009);
  out(gate,4,OtaFrame.object("Mode",2),null,1011);
  check(starts[0]==1,"durable start");
  in(gate,4,OtaFrame.object("Result",true),1012);
  Object target=OtaFrame.object("OtaVersion",profile.version);
  in(gate,5,null,1013);
  out(gate,5,target,null,1014);
  in(gate,6,target,1015);
  out(gate,6,candidate.manifest(),null,1016);
  long now=1017;
  for(Object row:BoundedJson.list(candidate.manifest())){
   String name=(String)BoundedJson.map(row).get("Name");
   int length=candidate.size(name);
   for(int start=0;start<length;start+=51200){
    int size=Math.min(51200,length-start);
    Object part=OtaFrame.object("Name",name,"Start",start,"Size",size);
    in(gate,7,part,now++);
    out(gate,7,part,candidate.slice(name,start,size),now++);
   }
  }
  check(gate.covered()==profile.apSize,"full AP coverage");
  in(gate,9,null,now++);
  check(gate.phase()==OfficialOtaGate.Phase.INSTALLING&&!gate.freshBoot(now),"install signal and pending readback");
  query(gate,1,null,version(profile.version),now++);
  query(gate,11,null,OtaFrame.object("Result",true),now+1);
  check(gate.freshBoot(now+3),"fresh target boot and idle");
 }

 private static Object version(String os){
  return OtaFrame.object("OsVersion",os,"OtaValidationState","idle","OtaValidationConfirmed",true,"PackageTypes",Collections.singletonList("files"));
 }
 private static void query(OfficialOtaGate gate,int type,Object request,Object reply,long now){
  out(gate,type,request,null,now);
  in(gate,type,reply,now+1);
 }
 private static void out(OfficialOtaGate gate,int type,Object json,byte[] bytes,long now){
  check(gate.outbound("glasses",OtaFrame.encode(type,json,bytes),now,true,true),"outbound type "+type+": "+gate.error());
 }
 private static void in(OfficialOtaGate gate,int type,Object json,long now){
  gate.inbound("glasses",OtaFrame.encode(type,json,null),now);
 }
 private static void check(boolean condition,String message){
  if(!condition)throw new AssertionError(message);
 }
}
