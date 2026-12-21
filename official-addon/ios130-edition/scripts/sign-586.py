#!/usr/bin/env python3
"""Re-sign the 586 experimental IPA with a development identity and profile.

Usage:
  python3 scripts/sign-586.py UNSIGNED.IPA OUT_DIR --profile PATH.mobileprovision \
      [--identity "Apple Development: ... (TEAMID)"]

Entitlements come from the provisioning profile itself, so the signature cannot
grant anything the profile does not already allow.
"""
import argparse, json, os, plistlib, shutil, subprocess, zipfile


def run(cmd, **kw):
    result = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if result.returncode:
        raise SystemExit("failed: %s\n%s\n%s" % (" ".join(cmd), result.stdout, result.stderr))
    return result


def entitlements_from_profile(profile, work):
    """codesign needs the entitlement dictionary as plist bytes."""
    plist = os.path.join(work, "profile.plist")
    run(["security", "cms", "-D", "-i", profile, "-o", plist])
    with open(plist, "rb") as handle:
        data = plistlib.load(handle)
    ent = data.get("Entitlements")
    if not ent:
        raise SystemExit("profile carries no entitlements")
    out = os.path.join(work, "entitlements.plist")
    with open(out, "wb") as handle:
        plistlib.dump(ent, handle)
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("unsigned")
    parser.add_argument("out")
    parser.add_argument("--profile", required=True)
    parser.add_argument("--identity", default="Apple Development: 382716335@qq.com (58669CWLA6)")
    args = parser.parse_args()
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    work = os.path.join(out, "work")
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    run(["unzip", "-q", os.path.abspath(args.unsigned), "-d", work])
    payload = os.path.join(work, "Payload")
    apps = [name for name in os.listdir(payload) if name.endswith(".app")]
    if len(apps) != 1:
        raise SystemExit("expected one app in Payload")
    app = os.path.join(payload, apps[0])
    info_path = os.path.join(app, "Info.plist")
    with open(info_path, "rb") as handle:
        info = plistlib.load(handle)
    changed = []
    for key in ("UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace"):
        if info.get(key) is not True:
            info[key] = True
            changed.append(key)
    if changed:
        with open(info_path, "wb") as handle:
            plistlib.dump(info, handle)
    shutil.copyfile(args.profile, os.path.join(app, "embedded.mobileprovision"))
    ent_file = entitlements_from_profile(os.path.abspath(args.profile), work)
    sign = ["codesign", "-f", "-s", args.identity, "--entitlements", ent_file]
    nested = []
    for root, dirs, files in os.walk(os.path.join(app, "Frameworks")):
        for name in dirs:
            if name.endswith((".framework", ".appex", ".xpc")):
                nested.append(os.path.join(root, name))
        for name in files:
            if name.endswith((".dylib", ".so")):
                nested.append(os.path.join(root, name))
    for path in sorted(nested, key=len, reverse=True):
        run(sign + [path])
    run(sign + [app])
    run(["codesign", "--verify", "--deep", "--strict", app])
    name = os.path.basename(args.unsigned).replace("-unsigned.ipa", "-development.ipa")
    if name == os.path.basename(args.unsigned):
        name = os.path.splitext(name)[0] + "-development.ipa"
    target = os.path.join(out, name)
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for root, dirs, files in os.walk(payload):
            for item in files:
                full = os.path.join(root, item)
                archive.write(full, os.path.relpath(full, work))
    digest = run(["shasum", "-a", "256", target]).stdout.split()[0]
    report = {"signed": True, "path": target, "bytes": os.path.getsize(target),
              "sha256": digest, "identity": args.identity, "plistChanges": changed,
              "entitlementsFromProfile": True}
    with open(os.path.join(out, "sign-result.json"), "w") as handle:
        json.dump(report, handle, indent=2)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
