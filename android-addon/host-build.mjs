import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {profileFor,assertBuildProfile,verifyHost} from './host-profiles.mjs';
import {queueHookFor,fileHookFor,EVENT_GUARD,LOG_CONSUME} from './ota-hooks.mjs';

const root=path.dirname(fileURLToPath(import.meta.url));
const sha256=b=>crypto.createHash('sha256').update(b).digest('hex');
function wrapText(text,name,signature,args) {
  const original='turboioOriginal_'+name;
  const header='.method public final '+name+signature;
  if(text.includes(original+'(')) {
    const start=text.indexOf(header+'\n');
    if(start<0)throw new Error('Generated wrapper missing');
    const end=text.indexOf('.end method',start);
    if(end<0)throw new Error('Truncated wrapper');
    text=text.slice(0,start)+text.slice(end+'.end method'.length);
  } else {
    if(text.split(header).length!==2)throw new Error('Method signature mismatch: '+name);
    text=text.replace(header,'.method public final '+original+signature);
  }
  const className=text.match(/^\.class[^\n]* (L[^;]+;)$/m)?.[1];
  if(!className)throw new Error('Class header missing');
  const invoke='invoke-virtual/range {'+args+'}, '+className+'->'+original+signature;
  const map={onAsrResult:'dispatchAsr(Ljava/lang/Object;Ljava/lang/String;ZLjava/lang/String;)V',onNlpResult:'dispatchNlp(Ljava/lang/Object;Ljava/lang/Object;)V',onResponseComplete:'dispatchComplete(Ljava/lang/Object;)V',onPostResume:'install(Landroid/app/Activity;)V',onProactiveHint:'dispatchProactiveHint(Ljava/lang/Object;Ljava/lang/Object;)V'};
  const bridge='invoke-static/range {'+args+'}, Lcom/turboio/addon/TurboAddon;->'+map[name];
  const body=name!=='onPostResume'? '    :turboio_try\n    '+bridge+'\n    :turboio_try_end\n    return-void\n    :turboio_error\n    move-exception v0\n    '+invoke+'\n    return-void' : '    '+invoke+'\n    :turboio_try\n    '+bridge+'\n    :turboio_try_end\n    return-void\n    :turboio_error\n    move-exception v0\n    return-void';
  return text+'\n'+header+'\n    .locals 1\n'+body+'\n    .catch Ljava/lang/Throwable; {:turboio_try .. :turboio_try_end} :turboio_error\n.end method\n';
}
export function planHookWrites(abi, profile = { version: '1.0.5' }) {
  const writes=new Map();
  const transform=(file,fn)=>{const source=writes.get(file)??fs.readFileSync(file,'utf8');writes.set(file,fn(source));};
  transform(abi.listener,t=>wrapText(t,'onAsrResult','(Ljava/lang/String;ZLjava/lang/String;)V','p0 .. p3'));
  transform(abi.listener,t=>wrapText(t,'onNlpResult','(Lcom/rayneo/airuntime/controller/NlpResult;)V','p0 .. p1'));
  transform(abi.listener,t=>wrapText(t,'onResponseComplete','()V','p0 .. p0'));
  transform(abi.activity,t=>wrapText(t,'onPostResume','()V','p0 .. p0'));
  if(abi.proactiveHintListener)transform(abi.proactiveHintListener,t=>wrapText(t,'onProactiveHint','(Lcom/rayneo/airuntime/controller/RayNeoProactiveHint;)V','p0 .. p1'));
  const eventName=abi.eventMethod||'z';
  const eventHeader='.method public final '+eventName+'(Ljava/lang/String;Ljava/util/Map;)V';
  transform(abi.event,source=>{
    let t=source;
    if(t.includes('turboioOriginal_'+eventName+'(')){const start=t.indexOf(eventHeader+'\n');if(start<0)throw new Error('Missing event wrapper');const end=t.indexOf('.end method',start);if(end<0)throw new Error('Truncated event wrapper');t=t.slice(0,start)+t.slice(end+11);}
    else {if(t.split(eventHeader).length!==2)throw new Error('Event signature mismatch');t=t.replace(eventHeader,'.method public final turboioOriginal_'+eventName+'(Ljava/lang/String;Ljava/util/Map;)V');}
    const eventClass=source.match(/^\.class[^\n]* (L[^;]+;)$/m)?.[1];
    if(!eventClass)throw new Error('Event class header missing');
    return t+'\n'+eventHeader+'\n    .locals 1\n'+(abi.ota?EVENT_GUARD:'')+'\n'+LOG_CONSUME+'    invoke-virtual {p0, p1, p2}, '+eventClass+'->turboioOriginal_'+eventName+'(Ljava/lang/String;Ljava/util/Map;)V\n    :turboio_nav_try\n    invoke-static {p1, p2}, Lcom/turboio/addon/NativeTransfer;->event(Ljava/lang/String;Ljava/util/Map;)V\n    :turboio_nav_end\n    return-void\n    :turboio_nav_error\n    move-exception v0\n    return-void\n    .catch Ljava/lang/Throwable; {:turboio_nav_try .. :turboio_nav_end} :turboio_nav_error\n.end method\n';
  });
  if(abi.ota){transform(abi.ota.queue,t=>queueHookFor(profile,t));transform(abi.ota.sender,t=>fileHookFor(profile,t));}
  return writes;
}
// 609 ships with 65,525 method references in classes5. Move the reviewed
// event class within the fresh decode so both changed DEXes carry hooks.
export function placeHookWrites(host,profile,abi,writes,{dryRun=false}={}) {
  if (profile.code !== 609) return;
  const relative = path.join("com","rayneo","rayneo_venus_sdk_plugin","y4.smali");
  const source = path.join(host,"smali_classes5",relative);
  const target = path.join(host,"smali_classes7",relative);
  if (abi.event !== source || !writes.has(source) || fs.existsSync(target) ||
      !fs.existsSync(path.join(host,"smali_classes7")))
    throw new Error("Unexpected 609 event DEX layout");
  if (!dryRun) {
    fs.mkdirSync(path.dirname(target),{recursive:true});
    fs.renameSync(source,target);
  }
  writes.set(target,writes.get(source));
  writes.delete(source);
}
export function hookDexSlots(writes,hostRoot) {
  const slots=new Set();
  for(const file of writes.keys()) {
    const relative=path.relative(hostRoot,file).split(path.sep);
    const match=/^smali(?:_classes([2-9][0-9]*))?$/.exec(relative[0]);
    if(!match||relative.length<2)throw new Error('Hook class outside a smali directory: '+file);
    slots.add(match[1]?'classes'+match[1]+'.dex':'classes.dex');
  }
  if(!slots.size)throw new Error('No hook classes planned');
  return [...slots].sort((a,b)=>a.localeCompare(b,undefined,{numeric:true}));
}
export function runTool(bin,args,options={}) {
  const result=spawnSync(bin,args,{...options,encoding:'utf8'});
  if(result.error)throw result.error;
  if(result.status!==0)throw new Error('Tool failed: '+bin+' (status '+result.status+')');
  return (result.stdout||'')+(result.stderr||'');
}
export const hostApi={profileFor,assertBuildProfile,verifyHost,
  prepareOfficialOta({python,runner,options,sourceCopy,base,out,receipt}){
    runner(python,[path.join(root,'package-official-ota-preparation.py'),'--guarded','--auto',sourceCopy,base,out,'--receipt',receipt],options);
    return JSON.parse(fs.readFileSync(out.replace(/\.[^./\\]+$/,'.audit.json'),'utf8'));
  }};
export function build({source,workParent,dex,java,apktool,python='python3',runner=runTool},api=hostApi) {
  source=path.resolve(source);dex=path.resolve(dex);
  const sha=sha256(fs.readFileSync(source));
  const profile=api.profileFor(sha);
  api.assertBuildProfile(profile);
  const profileSnapshot=JSON.parse(JSON.stringify(profile));
  const profileSha256=sha256(JSON.stringify(profileSnapshot));
  const supported = [
    {version:'1.0.5',code:201}, {version:'1.0.7',code:230},
    {version:'1.0.20',code:309}, {version:'1.0.30',code:523},
    {version:'1.0.36',code:554},
    {version:'1.1.0',code:579},
    {version:'1.1.1',code:586},
    {version:'1.1.5',code:609},
  ];
  if(!supported.some(s=>s.version===profile.version&&s.code===profile.code))throw new Error('Unsupported host version or build code');
  fs.mkdirSync(workParent,{recursive:true});
  const work=fs.mkdtempSync(path.join(workParent,'turbo-build-'));
  const host=path.join(work,'host');
  const runApktool=args=>java?runner(java,['-jar',apktool,...args],{stdio:'inherit'}):runner('apktool',args,{stdio:'inherit'});
  const toolVersions={node:process.version,apktool:String(java?runner(java,['-jar',apktool,'--version'],{stdio:'pipe'}):runner('apktool',['--version'],{stdio:'pipe'})).trim(),python:String(runner(python,['--version'],{stdio:'pipe'})).trim()};
  if(java)toolVersions.java=String(runner(java,['-version'],{stdio:'pipe'})).trim();
  const sourceCopy=path.join(work,'source.apk'),dexCopy=path.join(work,'addon.dex');
  fs.copyFileSync(source,sourceCopy,fs.constants.COPYFILE_EXCL);
  if(sha256(fs.readFileSync(sourceCopy))!==sha)throw new Error('Source changed during preparation');
  fs.copyFileSync(dex,dexCopy,fs.constants.COPYFILE_EXCL);
  const addonSha256=sha256(fs.readFileSync(dexCopy));
  runApktool(['d','--no-res','--output',host,sourceCopy]);
  const abi=api.verifyHost(host,profile);
  const writes=planHookWrites(abi, profile);
  placeHookWrites(host,profile,abi,writes);
  const hookDex=hookDexSlots(writes,host);
  for(const [file,text] of writes)fs.writeFileSync(file,text);
  const assembled=path.join(work,'host-assembled.apk'),candidate=path.join(work,'candidate.apk');
  runApktool(['b',host,'-o',assembled]);
  const pythonOptions={stdio:'inherit',env:{...process.env,PYTHONUTF8:'1'}};
  const hookArgs=hookDex.flatMap(slot=>['--hook-dex',slot]);
  runner(python,[path.join(root,'assemble_apk.py'),sourceCopy,assembled,dexCopy,candidate,'--public-assets',...hookArgs],pythonOptions);
  runner(python,[path.join(root,'verify_apk.py'),sourceCopy,candidate,'--public-assets',...hookArgs],pythonOptions);
  // GUARD single-package policy: every release build carries the official OTA
  // guard (two-slot native routing patch + guarded marker + audited receipt).
  const baseOutputSha256=sha256(fs.readFileSync(candidate));
  const baseReceipt=path.join(work,'base-receipt.json');
  fs.writeFileSync(baseReceipt,JSON.stringify({schemaVersion:1,work:path.resolve(work),sourceSha256:sha,inputSha256:sha,addonSha256,profile:profileSnapshot,profileSha256,adapter:profile.adapterId,toolVersions,hookDex,
    checks:{admission:true,hostAbi:true,hookPlan:true,verifyApk:true},outputSha256:baseOutputSha256},null,2)+'\n',{flag:'wx'});
  const guarded=path.join(work,'guarded.apk');
  const guardReport=api.prepareOfficialOta({python,runner,options:pythonOptions,sourceCopy,base:candidate,out:guarded,receipt:baseReceipt});
  if(!guardReport||guardReport.mode!=='OFFICIAL-OTA-GUARD-02'||guardReport.marker!=='assets/turboio/official-ota-guarded.txt')
    throw new Error('Guarded derivation did not report the official OTA guard mode');
  const outputSha256=sha256(fs.readFileSync(guarded));
  if(guardReport.sha256!==outputSha256||guardReport.baseSha256!==baseOutputSha256)
    throw new Error('Guarded artifact changed after its audited derivation');
  const report={schemaVersion:1,work:path.resolve(work),sourceSha256:sha,inputSha256:sha,addonSha256,profile:profileSnapshot,profileSha256,adapter:profile.adapterId,toolVersions,hookDex,
    checks:{admission:true,hostAbi:true,hookPlan:true,verifyApk:true,officialOtaGuard:true},
    outputSha256,baseOutputSha256,guarded:true,guardedReceipt:path.resolve(guarded.replace(/\.[^./\\]+$/,'.audit.json')),
    officialOtaGuard:{mode:guardReport.mode,marker:guardReport.marker,originalLibrarySHA256:guardReport.originalLibrarySHA256,librarySHA256:guardReport.librarySHA256,changesOnlyTwoSerializedURLs:guardReport.changesOnlyTwoSerializedURLs===true,upgradeSendingEnabled:guardReport.upgradeSendingEnabled===true},
    originalSignaturePreserved:false,credentialsBundled:false,installed:false,flashed:false,runtimeValidated:false,nonRootValidated:false};
  return {work,candidate:guarded,report};
}
export function publish(result,destination,receiptPath) {
  if(fs.existsSync(destination)||fs.existsSync(receiptPath))throw new Error('Refusing to overwrite existing output or receipt');
  if(sha256(fs.readFileSync(result.candidate))!==result.report.outputSha256)throw new Error('Candidate changed after verification');
  const stagedReceipt=path.join(result.work,'receipt.json');
  fs.writeFileSync(stagedReceipt,JSON.stringify(result.report,null,2)+'\n',{flag:'wx'});
  const stagedApk=path.join(result.work,'publish-ready.apk');
  fs.copyFileSync(result.candidate,stagedApk,fs.constants.COPYFILE_EXCL);
  if(sha256(fs.readFileSync(stagedApk))!==result.report.outputSha256)throw new Error('Candidate changed while staging publication');
  let receiptCreated=false;
  try {
    fs.linkSync(stagedReceipt,receiptPath);
    receiptCreated=true;
    fs.linkSync(stagedApk,destination);
  } catch(e) {
    if(receiptCreated)fs.unlinkSync(receiptPath);
    throw e;
  }
  fs.unlinkSync(stagedApk);
  return {output:destination,receipt:receiptPath,work:result.work};
}
