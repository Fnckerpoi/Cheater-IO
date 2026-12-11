import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import {build,publish} from '../host-build.mjs';
import {profileFor,assertBuildProfile,verifyHost} from '../host-profiles.mjs';
import {packageApk} from '../package.mjs';
import {packageWindows} from '../package-tmig1-windows.mjs';
const sha=b=>crypto.createHash('sha256').update(b).digest('hex');
const profile=profileFor('770ba0793d31609aa1e4477db2f8a7aec2c8acc4d9c6ab43d57b0dfc720d3ab3');
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'host-build-test-'));
const source=path.join(tmp,'fixture.apk'),dex=path.join(tmp,'fixture.dex');
fs.writeFileSync(source,'fixture input (not a real APK)');fs.writeFileSync(dex,'fixture dex');
const fixture=(hostProfile=profile)=>{
 const files={};
 for(const [descriptor,line] of hostProfile.baseline){const f=descriptor.slice(1,-1)+'.smali';files[f]=(files[f]||'.class public '+descriptor+'\n')+(line.startsWith('"')?'const-string v0, '+line:line)+'\n'+(line.startsWith('.method')?'    .locals 0\n    return-void\n.end method\n':'');}
 return files;
};
const api={profileFor:()=>profile,assertBuildProfile,verifyHost};
let fixtures=fixture(),calls=[],lastHost,slotForFile=()=> 'smali_classes2';
function runner(bin,args,options){
 calls.push([bin,args]);
 if(args.includes('--version')||args.includes('-version'))return bin+' fixture-version';
 const a=args[0]==='-jar'?args.slice(2):args;
 if(a[0]==='d'){lastHost=a[a.indexOf('--output')+1];assert.equal(fs.existsSync(lastHost),false);for(const [f,text] of Object.entries(fixtures)){const file=path.join(lastHost,slotForFile(f),f);fs.mkdirSync(path.dirname(file),{recursive:true});fs.writeFileSync(file,text);}return '';}
 if(a[0]==='b'){fs.writeFileSync(a[a.indexOf('-o')+1],'fixture assembled');return '';}
 if(path.basename(a[0])==='assemble_apk.py'){assert.equal(options.env.PYTHONUTF8,'1');fs.writeFileSync(a[4],'fixture verified candidate');return '';}
 if(path.basename(a[0])==='verify_apk.py'){assert.equal(options.env.PYTHONUTF8,'1');return '';}
 throw new Error('Unexpected runner invocation');
}
const options={source,dex,workParent:path.join(tmp,'work'),runner};
try {
 for(const entry of [()=>packageApk(source,{options:{runner}}),()=>packageWindows([source,tmp,dex,'java','apktool.jar','python'],{options:{runner}})]){assert.throws(entry,/Unsupported/);assert.equal(calls.length,0);}
 assert.equal(fs.existsSync(options.workParent),false);
 for(const status of ['draft','revoked']){const p={...profile,status};assert.throws(()=>build(options,{...api,profileFor:()=>p}),/not approved/);assert.equal(calls.length,0);}
 assert.throws(()=>build(options,{...api,profileFor:()=>({...profile,adapterId:'unknown'})}),/adapter/);assert.equal(calls.length,0);
 fixtures=fixture();delete fixtures['H7/c$c.smali'];
 assert.throws(()=>build(options,api),/Missing|ABI/);
 assert.equal(calls.some(([,a])=>a[0]==='b'),false);
 assert.equal(fs.readdirSync(options.workParent).length,1);
 assert.equal(fs.existsSync(path.join(tmp,'published.apk')),false);
 fixtures=fixture();fixtures['com/rayneo/rayneo_venus_sdk_plugin/j.smali']+='\n.method public final z(Ljava/lang/String;Ljava/util/Map;)V\n.end method\n';
 calls=[];assert.throws(()=>build(options,api),/ABI mismatch/);
 // Simulate an ABI provider admitting a malformed late hook to exercise plan atomicity.
 const laxApi={...api,verifyHost:host=>({listener:path.join(host,'smali_classes2/H7/c$c.smali'),activity:path.join(host,'smali_classes2/com/rayneo/venus/MainActivity.smali'),event:path.join(host,'smali_classes2/com/rayneo/rayneo_venus_sdk_plugin/j.smali'),ota:{queue:path.join(host,'smali_classes2/E3/V.smali'),sender:path.join(host,'smali_classes2/E3/u.smali')}})};
 assert.throws(()=>build(options,laxApi),/Event signature mismatch/);
 for(const [f,text] of Object.entries(fixtures))assert.equal(fs.readFileSync(path.join(lastHost,'smali_classes2',f),'utf8'),text,'No writes before the entire plan succeeds');
 assert.equal(calls.some(([,a])=>a[0]==='b'),false);
 fixtures=fixture();calls=[];
 const first=build(options,api);
 const listener=fs.readFileSync(path.join(first.work,'host/smali_classes2/H7/c$c.smali'),'utf8');
 for(const name of ['onAsrResult','onNlpResult','onResponseComplete'])assert.match(listener,new RegExp('turboioOriginal_'+name));
 const event=fs.readFileSync(path.join(first.work,'host/smali_classes2/com/rayneo/rayneo_venus_sdk_plugin/j.smali'),'utf8');
 assert.match(event,/GlassesLog;->consume/);
 assert.ok(event.indexOf('GlassesLog;->consume')<event.indexOf('->turboioOriginal_z('));
 const defaultEntry=packageApk(source,{outputDirectory:path.join(tmp,'default-entry'),options:{dex,runner},hostApi:api});
 const windowsEntry=packageWindows([source,path.join(tmp,'windows-entry'),dex,'java','apktool.jar','python'],{options:{runner},hostApi:api});
 const defaultReport=JSON.parse(fs.readFileSync(defaultEntry.receipt));
 const windowsReport=JSON.parse(fs.readFileSync(windowsEntry.receipt));
 for(const field of ['inputSha256','outputSha256','profileSha256','adapter','checks','hookDex'])assert.deepEqual(defaultReport[field],windowsReport[field]);
 assert.equal(fs.existsSync(defaultEntry.output),true);assert.equal(fs.existsSync(windowsEntry.output),true);
 const second=build({...options,java:'java',apktool:'apktool.jar',python:'python'},api);
 assert.notEqual(first.work,second.work);
 for(const f of Object.keys(fixtures))assert.equal(fs.readFileSync(path.join(first.work,'host/smali_classes2',f),'utf8'),fs.readFileSync(path.join(second.work,'host/smali_classes2',f),'utf8'));
 const destination=path.join(tmp,'published.apk'),receipt=path.join(tmp,'receipt.json');
 publish(first,destination,receipt);
 const report=JSON.parse(fs.readFileSync(receipt));
 assert.equal(report.inputSha256,sha(fs.readFileSync(source)));
 assert.equal(report.outputSha256,sha(fs.readFileSync(destination)));
 assert.equal(report.profileSha256,sha(JSON.stringify(report.profile)));
 assert.equal(report.adapter,profile.adapterId);
 assert.equal(report.work,path.resolve(first.work));
 const receiptFailure=build(options,api),failedReceipt=path.join(tmp,'failed-receipt.json'),failedOutput=path.join(tmp,'failed-publish.apk');
 const realLink=fs.linkSync;
 try {
   fs.linkSync=(src,dst)=>{if(dst===failedReceipt)throw Object.assign(new Error('fixture ENOSPC'),{code:'ENOSPC'});return realLink(src,dst);};
   assert.throws(()=>publish(receiptFailure,failedOutput,failedReceipt),/ENOSPC/);
   assert.equal(fs.existsSync(failedReceipt),false);assert.equal(fs.existsSync(failedOutput),false);
 } finally {fs.linkSync=realLink;}
 const receiptRace=build(options,api),raceReceipt=path.join(tmp,'race-receipt.json'),raceOutput=path.join(tmp,'race.apk');
 try {
   fs.linkSync=(src,dst)=>{if(dst===raceReceipt){fs.writeFileSync(raceReceipt,'user receipt',{flag:'wx'});}return realLink(src,dst);};
   assert.throws(()=>publish(receiptRace,raceOutput,raceReceipt),/EEXIST/);
   assert.equal(fs.readFileSync(raceReceipt,'utf8'),'user receipt');assert.equal(fs.existsSync(raceOutput),false);
 } finally {fs.linkSync=realLink;}
 const apkFailure=build(options,api),rollbackReceipt=path.join(tmp,'rollback-receipt.json'),rollbackOutput=path.join(tmp,'rollback.apk');
 try {
   fs.linkSync=(src,dst)=>{if(dst===rollbackOutput)throw new Error('fixture APK link failed');return realLink(src,dst);};
   assert.throws(()=>publish(apkFailure,rollbackOutput,rollbackReceipt),/APK link failed/);
   assert.equal(fs.existsSync(rollbackReceipt),false);assert.equal(fs.existsSync(rollbackOutput),false);
 } finally {fs.linkSync=realLink;}
 assert.equal(report.toolVersions.apktool,'apktool fixture-version');
 assert.deepEqual([report.installed,report.flashed,report.runtimeValidated],[false,false,false]);
 assert.throws(()=>publish(second,destination,receipt),/overwrite/);
 assert.equal(sha(fs.readFileSync(destination)),report.outputSha256);
 const bad=path.join(tmp,'failed.apk');
 assert.throws(()=>build({...options,runner:(bin,args,opts)=>{if(path.basename(args[0])==='verify_apk.py')throw new Error('audit failed');return runner(bin,args,opts);}},api),/audit failed/);
 assert.equal(fs.existsSync(bad),false);
 fs.writeFileSync(second.candidate,'tampered');
 assert.throws(()=>publish(second,path.join(tmp,'tampered.apk'),path.join(tmp,'tampered.json')),/changed after verification/);
 assert.equal(fs.existsSync(path.join(tmp,'tampered.apk')),false);
 
 // Exercise 1.0.7 build pipeline in fixture runner
 const profile107 = profileFor('30239f65d910cf7008cfdf6cfacd5c068c5877068b4a637027786377a9ce4f91');
 const fixture107 = () => {
   const files = {};
   for (const [descriptor, line] of profile107.baseline) {
     const f = descriptor.slice(1, -1) + '.smali';
     files[f] = (files[f] || '.class public ' + descriptor + '\n') + (line.startsWith('"') ? 'const-string v0, ' + line : line) + '\n' + (line.startsWith('.method') ? '    .locals 0\n    return-void\n.end method\n' : '');
   }
   return files;
 };
 fixtures = fixture107();
 calls = [];
 const api107 = { profileFor: () => profile107, assertBuildProfile, verifyHost };
 const build107 = build(options, api107);
 const listener107 = fs.readFileSync(path.join(build107.work, 'host/smali_classes2/q8/c$c.smali'), 'utf8');
 for (const name of ['onAsrResult', 'onNlpResult', 'onResponseComplete']) assert.match(listener107, new RegExp('turboioOriginal_' + name));
 const queue107 = fs.readFileSync(path.join(build107.work, 'host/smali_classes2/Y3/V.smali'), 'utf8');
 assert.match(queue107, /LY3\/V;->turboioOriginal_o\(LY3\/S;\)V/);
 const file107 = fs.readFileSync(path.join(build107.work, 'host/smali_classes2/Y3/u.smali'), 'utf8');
 assert.match(file107, /LY3\/u;->turboioOriginal_u\(Ljava\/io\/File;Ljava\/lang\/String;Lk4\/q;Ljava\/lang\/String;\)Ljava\/lang\/String;/);

 const profile120 = profileFor('05089c96fff1117a0fb9fe8bdc170ba5067bae3c91f8005bbc713440eac09673');
 const files120 = {};
 for (const [descriptor, line] of profile120.baseline) {
   const file = descriptor.slice(1, -1) + '.smali';
   files120[file] = (files120[file] || '.class public ' + descriptor + '\n') + (line.startsWith('"') ? 'const-string v0, ' + line : line) + '\n' + (line.startsWith('.method') ? '    .locals 0\n    return-void\n.end method\n' : '');
 }
 files120['vl0/g$b.smali']='.class public Lvl0/g$b;\n.method public final onProactiveHint(Lcom/rayneo/airuntime/controller/RayNeoProactiveHint;)V\n    .locals 0\n    return-void\n.end method\n';
 fixtures=files120;
 slotForFile=file=>file==='wl0/d$c.smali'?'smali_classes4':file==='com/rayneo/venus/MainActivity.smali'?'smali_classes5':file==='com/rayneo/rayneo_venus_sdk_plugin/o4.smali'?'smali_classes3':file==='com/ffalconxr/mercury/coreconnect/y0.smali'?'smali_classes6':file==='com/ffalconxr/mercury/coreconnect/w.smali'?'smali_classes7':'smali_classes2';
 calls=[];
 const build120=build(options,{profileFor:()=>profile120,assertBuildProfile,verifyHost});
 assert.match(fs.readFileSync(path.join(build120.work,'host/smali_classes3/com/rayneo/rayneo_venus_sdk_plugin/o4.smali'),'utf8'),/turboioOriginal_F/);
 assert.match(fs.readFileSync(path.join(build120.work,'host/smali_classes6/com/ffalconxr/mercury/coreconnect/y0.smali'),'utf8'),/turboioOriginal_s/);
 assert.match(fs.readFileSync(path.join(build120.work,'host/smali_classes7/com/ffalconxr/mercury/coreconnect/w.smali'),'utf8'),/turboioOriginal_v/);
 const hint120=fs.readFileSync(path.join(build120.work,'host/smali_classes2/vl0/g$b.smali'),'utf8');
 assert.match(hint120,/turboioOriginal_onProactiveHint/);
 assert.match(hint120,/TurboAddon;->dispatchProactiveHint/);
 const expectedSlots=['classes2.dex','classes3.dex','classes4.dex','classes5.dex','classes6.dex','classes7.dex'];
 assert.deepEqual(build120.report.hookDex,expectedSlots);
 for(const script of ['assemble_apk.py','verify_apk.py']){
   const args=calls.find(([,args])=>path.basename(args[0])===script)[1];
   assert.deepEqual(args.flatMap((arg,index)=>arg==='--hook-dex'?[args[index+1]]:[]),expectedSlots);
 }

 const profile130 = profileFor('95b31719b7f4e0229a20cb29f3885dcc5a192b9f681b35ee0892accb2100e6d9');
 fixtures = fixture(profile130);
 const expectedHooks = new Map([
   ['mm0/d$c.smali', ['dispatchAsr', 'dispatchNlp', 'dispatchComplete']],
   ['com/rayneo/venus/MainActivity.smali', ['TurboAddon;->install']],
   ['com/rayneo/rayneo_venus_sdk_plugin/r4.smali', ['turboioOriginal_E', 'GlassesLog;->consume']],
   ['lm0/k$b.smali', ['dispatchProactiveHint']],
   ['com/ffalconxr/mercury/coreconnect/y0.smali', ['turboioOriginal_s', 'OfficialOtaBridge;->allowQueue']],
   ['com/ffalconxr/mercury/coreconnect/w.smali', ['turboioOriginal_w', 'OfficialOtaBridge;->allowFile']],
 ]);
 slotForFile = file => expectedHooks.has(file) ? 'smali_classes4' : 'smali_classes3';
 calls = [];
 assert.throws(() => build(options, { ...api, profileFor: () => profile120 }), /ABI mismatch/);
 assert.equal(calls.some(([, args]) => args[0] === 'b'), false);
 const api130 = { ...api, profileFor: () => profile130 };
 const build130 = build(options, api130);
 assert.equal(build130.report.adapter, profile130.id);
 assert.deepEqual(build130.report.hookDex, ['classes4.dex']);
 for (const [file, original] of Object.entries(fixtures)) {
   const output = fs.readFileSync(path.join(build130.work, 'host', slotForFile(file), file), 'utf8');
   if (!expectedHooks.has(file)) {
     assert.equal(output, original, file);
     continue;
   }
   for (const method of expectedHooks.get(file)) assert.ok(output.includes(method), file + ' ' + method);
 }
 for (const file of expectedHooks.keys()) assert.ok(Object.hasOwn(fixtures, file), file);

 const guardFlag = '--official-ota-local-guard';
 assert.equal(calls.some(([,args]) => args.includes(guardFlag) || args.includes('--crown2-r2-guard')), false);
 calls = [];
 assert.throws(() => build({...options, officialOtaLocalGuard: true}, api107), /523/);
 assert.equal(calls.length, 0);
 slotForFile = file => file.startsWith('com/ffalconxr/mercury/coreconnect/') ? 'smali_classes3' : 'smali_classes4';
 for (const [option, suffix] of [['officialOtaLocalGuard', 'official-ota-local-guard'], ['crown2R2Guard', 'crown2-r2-guard']]) {
   calls = [];
   const guarded = packageApk(source, {outputDirectory: path.join(tmp, suffix), options: {dex, runner, [option]: true}, hostApi: api130});
   assert.equal(path.basename(guarded.output), 'TurboIO-RayNeo-1.0.30-' + suffix + '-unsigned.apk');
   assert.equal(path.basename(guarded.receipt), 'package-report-1.0.30-' + suffix + '.json');
   const receipt = JSON.parse(fs.readFileSync(guarded.receipt));
   assert.equal(receipt[option], true);
   const otherOption = option === 'crown2R2Guard' ? 'officialOtaLocalGuard' : 'crown2R2Guard';
   assert.equal(Object.hasOwn(receipt, otherOption), false);
   for (const script of ['assemble_apk.py', 'verify_apk.py']) {
     const [,args] = calls.find(([,a]) => path.basename(a[0]) === script);
     assert.deepEqual(args.filter(arg => arg === guardFlag || arg === '--crown2-r2-guard'), ['--' + suffix], script);
     assert.ok(args.includes('--public-assets'), script);
     assert.deepEqual(args.flatMap((arg,i) => arg==='--hook-dex' ? [args[i+1]] : []), ['classes3.dex','classes4.dex']);
   }
 }
 console.log('Host build fixtures passed through 1.0.30 (523).');
} finally {fs.rmSync(tmp,{recursive:true,force:true});}
