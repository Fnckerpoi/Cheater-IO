import assert from 'node:assert/strict';
import {parsePackageArgs} from '../package.mjs';
const parsed=parsePackageArgs(['source.apk','--java','C:/jdk/java.exe','--apktool','C:/tools/apktool.jar','--python','C:/python/python.exe','--dex','addon.dex','--output-dir','artifacts/run']);
assert.deepEqual(parsed,{source:'source.apk',outputDirectory:'artifacts/run',options:{java:'C:/jdk/java.exe',apktool:'C:/tools/apktool.jar',python:'C:/python/python.exe',dex:'addon.dex'}});
for(const args of [[],['a.apk','extra.apk'],['a.apk','--java','java'],['a.apk','--apktool','tool.jar'],['a.apk','--python','']]) assert.throws(()=>parsePackageArgs(args));
assert.deepEqual(parsePackageArgs(['source.apk', '--official-ota-local-guard']).options, {officialOtaLocalGuard: true});
assert.deepEqual(parsePackageArgs(['source.apk', '--crown2-r2-guard']).options, {crown2R2Guard: true});
assert.throws(() => parsePackageArgs(['source.apk', '--crown2-r2-guard', '--official-ota-local-guard']), /guard/i);
console.log('package CLI options validated');
