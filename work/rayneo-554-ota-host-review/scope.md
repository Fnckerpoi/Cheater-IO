# Case Scope

## meta
- case_id: rayneo-554-ota-host-review
- created: 2026-12-06T17:14:22.7216119+08:00
- operator: local
- project_root: C:\Users\duriea\Documents\GitHub\Cheater-IO
- primary_skill: apk-reverse/SKILL.md
- primary_id: R1
- lead_role: lead
- specialist_roles: []
- hint: Inspect owner-operated RayNeo Android 1.0.36 OTA host ABI
- preset: own-system

## auth
- status: granted
- basis: own_system
- evidence_of_auth: User instruction (2026-12-06): install/start OTA on their reconnected phone
- MUST NOT proceed if status != granted

## in_scope
- assets:
  - C:\Users\duriea\Documents\GitHub\Cheater-IO\artifacts\tmg5-10611\guard07-309-20261206\device-check\host-1.0.36-source.apk
  - ADB-connected RayNeo YAL-AL10 / com.rayneo.venus.pub (owner-operated phone)
- surfaces: []
- activities: []

## out_of_scope
- assets: []
- activities: [dos, phishing_real_users, unrestricted_exfil]

## network_profile
- mode: lab_only
- notes: |
    offline | lab_only | authorized_target_only | unrestricted_lab
    Change mode only after auth.status = granted.

## deliverables
- report: true
- field_journal: true
- diagrams: true
- timeline: true

## constraints
- timebox: {}
- stealth: low
- data_handling: anonymize

## signoff
- ready_for_act: true
- checklist:
  - [x] auth.status = granted
  - [x] in_scope.assets non-empty OR offline sample path set
  - [x] network_profile.mode chosen
  - [ ] out_of_scope reviewed
  - [ ] roles assigned (see skills/ops/role-map.md)

## ops_refs
- skills/ops/scope-contract.md
- skills/ops/evidence-finding-path.md
- skills/ops/role-map.md
- skills/ops/timeline-workitem.md
- skills/ops/IDENTITY.md