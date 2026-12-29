from pathlib import Path
import shutil
from collections import Counter

source=Path(r'E:\NearBind\phase-1\documentation\build_reference.py')
exec(source.read_text(encoding='utf8').split("d.add_heading('Nearbind feature and release planner',0)")[0])
OUT=Path(__file__).parent
for border in d.styles['Title'].element.xpath('./w:pPr/w:pBdr'):
    border.getparent().remove(border)
sec.header.paragraphs[0].text='Nearbind — feature inventory and release plan'
d.add_heading('Nearbind feature inventory and release plan',0)
p('Revision 2.0; updated 29 December 2026. Android 2.0.4 (code 7), Windows 2.0.3, branch phase-2, commit 4e32622.')
p('This replaces the original proposed roadmap with the actual implementation split. Phase 1 established Android–Windows sharing. Phase 2 adds general files, groups, screen viewing, phone projection and remote input. Phase 3 and Phase 4 below remain proposed release groupings.')
p('A checked box means included in the indicated phase, not fully tested or published. Phase 1 features are also retained in Phase 2. An unchecked box means not released in either current phase; reference code may already exist. “Not released” must not be read as “no code exists.”')
table(['Status','Meaning'],[
('Phase 1','Implemented/enabled in the Phase 1 Windows–Android scope; retained in Phase 2.'),
('Phase 2','Implemented/enabled in the Phase 2 candidate. Some physical-device verification remains pending.'),
('Source only','Reference code or assets exist; not an enabled, validated Nearbind release. Future phase is proposed.'),
('Planned','Implementation has not been established. Requires design and engineering.'),
('Partial','Some related behavior exists; the full item is not established or verified.')])
h('1. Phase summary')
table(['Phase','Included scope / next work'],[
('1 — Everyday bridge','Android and Windows; discovery, direct trust/pairing, text/links, images, screenshots, optional automatic photo/screenshot sharing, progress/history and local troubleshooting.'),
('2 — Send anything and control screens','General files, multi-file/share-sheet/drag-drop workflows, multi-device groups and relay, resend/deletion controls, screen viewing, phone projection, trackpad and keyboard. Candidate builds exist; hardware acceptance remains open.'),
('3 — Stay in your flow (proposed)','Enable and validate Windows/Android notch features, notification filters/sync, supported call actions, media controls, browser bridge and tray/notification refinements.'),
('4 — Cross-platform workspace (proposed)','Release macOS and iOS companions; their platform-specific notch/Live Activity features, ReplayKit and cross-platform interoperability. Screen/input/group work already included in Phase 2 must not be counted again as new Phase 4 work.')])
p('Release evidence: the owner reported Phase 1 feature/uninstall success and Windows Store publication. Phase 2 has 20 passing desktop automated tests, packaged Windows/API/browser checks, and Android release/lint/signature checks. Phone screenshots and regression reports led to fixes through Android 2.0.4; they do not establish a complete physical acceptance pass. No Apple release build or complete three-device hardware test has been recorded. [S1–S4]')

# Feature | first implemented phase/status | limitation or future destination.
groups={
'Connections, discovery and trust [S1–S3]': '''
Nearby device discovery over mDNS/Bonjour|Phase 1|Same local network; discovery depends on Wi-Fi/router settings.
Local subnet scan and rescan|Phase 1|Guarded fallback scanning; physical network matrix remains useful.
Manual IP entry|Phase 1|Retained in Phase 2; not a new Phase 2 feature.
Device names, platform, address and online/connection state|Phase 1|Group-member state expands in Phase 2.
Invitation, acceptance and trusted-device confirmation|Phase 1|Phase 1 uses direct persistent trust.
Six-digit pairing verification|Phase 1|Compare on both devices before confirming.
Admin device and trusted group membership|Phase 2|Restored group roles; three-device testing pending.
Invite, accept, decline, confirm, revoke, leave and relinquish roles|Phase 2|Existing direct pairing is retained; new groups need a deliberate admin choice.
Direct peer delivery|Phase 1|Per-device targeting.
Admin relay and targeted group delivery|Phase 2|Physical multi-device relay verification pending.
Send text/content to all trusted devices|Phase 2|Only supported content and eligible trusted recipients.
Connection/activity information and troubleshooting|Phase 1|Phase 2 adds group and remote-session state.
Local-network operation without a cloud account|Phase 1|No off-network/cloud transfer implied.
''',
'Clipboard and quick sharing [S1–S3]': '''
Paired-device text and link transfer|Phase 1|Windows and Android.
Android compose, paste and send|Phase 1|Android clipboard restrictions still apply.
Windows clipboard monitoring and receiving|Phase 1|Received text is available for paste.
Android share sheet for text and images|Phase 1|General file MIME types expand in Phase 2.
Windows paste/compose and direct quick sending|Phase 1|Redundant top shortcut row was removed in Phase 2; main workflows remain.
Clipboard echo suppression|Phase 1|Prevents incoming content being immediately sent back.
Desktop clipboard history, basic search, clear, import/events|Phase 1|Basic history retained; do not assume every tab has full-text search.
Explicit Android Send to All text action|Phase 2|Alongside per-device send.
macOS clipboard monitoring and history|Source only|Proposed Phase 4; native source exists, release not verified.
''',
'Photos, screenshots and files [S1–S4]': '''
Image transfer in both directions|Phase 1|Android and Windows.
Phone screenshot sharing to Windows|Phase 1|Includes local saving and duplicate handling.
Optional automatic camera-photo and screenshot sharing|Phase 1|Explicit consent and photo permission; Phase 2 adds an in-app toggle.
PDFs, documents and arbitrary file types|Phase 2|Android receive limit is 200 MiB per file; not unlimited transfer.
Multiple-file selection on Android|Phase 2|Supported file picker/providers; hardware verification pending.
Android system share sheet for arbitrary files|Phase 2|Includes SEND_MULTIPLE; provider-specific testing pending.
Windows multiple-file chooser and drag-and-drop|Phase 2|Drop-to-all uses confirmation.
Images/text sent to one selected trusted peer|Phase 1|Retained in Phase 2.
File delivery to multiple trusted devices / group|Phase 2|Some workflows use all eligible peers rather than an arbitrary checkbox subset.
Transfer status, progress and success/failure feedback|Phase 1|Expanded for general-file delivery in Phase 2.
Screenshot duplicate suppression|Phase 1|Does not establish all-file or cross-restart deduplication.
Broader sender-scoped transfer-ID deduplication|Phase 2|Concurrent retries distinguish pending from complete; not persistent across restarts.
Basic transfer/file history and open/reveal|Phase 1|Open/reveal actions differ by platform.
Resend, clear/remove history and received-file deletion|Phase 2|Sent originals are not deleted. Removing history keeps the file.
Expanded transfer search and management|Phase 2|Transfer filtering is implemented; universal search across every platform is not established.
Windows local Downloads storage|Phase 1|Current Windows receiver uses Downloads directly; do not claim a NearBind subfolder on every platform.
Android generic-document publishing to Downloads/NearBind|Phase 2|Android 10+ uses MediaStore; Android 8/9 uses app-owned external Downloads with FileProvider access.
Desktop recent photos, previews, save and clear|Phase 1|Retained source/UI; check against each shipping build.
macOS files, folders and storage management|Source only|Proposed Phase 4; build, signing and interoperability testing needed.
''',
'Windows companion [S1–S4]': '''
Local service and web-based companion interface|Phase 1|Packaged Windows app, not a cloud web application.
LAN advertisement and discovery controls|Phase 1|Uses the established local protocol.
Direct pairing and per-device trust controls|Phase 1|Groups are a Phase 2 expansion.
Group management and member views|Phase 2|Admin/member workflows restored from dev.
History, photos, devices, snippets and images views|Phase 1|UI availability does not by itself establish a separate feature lifecycle.
Expanded transfer view and file actions|Phase 2|Resend, removal, deletion and filtering.
Notifications tab / notification management|Source only|Proposed Phase 3; hidden/blocked in current Phase 2.
Search within synced content and devices|Partial|Basic content/transfer search exists; complete device/all-tab search needs an audit, proposed Phase 3 polish.
Activity/terminal logs|Phase 1|Retained for troubleshooting.
Screenshot receiving and basic image handling|Phase 1|General documents/files expand in Phase 2.
Expose Windows screen to an approved Android peer|Phase 2|Native capture/metrics tests pass; phone experience still needs physical verification.
Display Android phone screen|Phase 2|Enabled in 2.0.2; simulated paired-stream receive/stop checks pass.
Remote mouse, trackpad and keyboard input|Phase 2|Windows approval, expiring sessions and stop controls required.
Dynamic Notch and notch clipboard/transfer controls|Source only|Proposed Phase 3; disabled in current packages.
Tray controls and tray refinements|Source only|Proposed Phase 3; dedicated tray completeness needs verification.
Media playback controls and browser bridge|Source only|Proposed Phase 3; media routes are blocked in Phase 2.
Installer, shortcuts and uninstall tooling|Phase 1|Phase 2 packages retain the established product identity.
Automatic launch at login / startup configuration|Not enabled|Automatic startup remains off; a complete user-facing configuration is not confirmed. Proposed Phase 3.
Visible Windows build/capability identification|Phase 2|Different running builds no longer silently reuse one another.
Minimal navigation without duplicate shortcut row|Phase 2|Removed Paste from PC / Photos / Devices / Transfers / Quick Send File shortcut row.
''',
'Android app and recent Phase 2 refinements [S2–S4]': '''
Nearby devices, rescan, manual IP and direct pairing|Phase 1|Group administration expands in Phase 2.
Quick Settings clipboard tile|Phase 1|Existing tile retained; OS-specific interactions need phone testing.
Basic image/screenshot receive and history|Phase 1|General-file handling expands in Phase 2.
General file send/receive and history management|Phase 2|Resend is a compact action inside each file card.
Automatic photo/screenshot sharing toggle|Phase 2|Tracks enabled state; enabling preserves disclosure/permission, disabling is immediate.
Phone screen capture permission and foreground sharing|Phase 2|Android permission must be approved; notification provides Stop.
View desktop in landscape|Phase 2|Fixed landscape and dark fullscreen theme in Android 2.0.4.
Trackpad in landscape|Phase 2|Fixed landscape and dark fullscreen theme in Android 2.0.3.
Left/right click, scrolling, dragging and keyboard|Phase 2|Direct signed UDP restored after Windows approval; relayed/fallback input uses serialized HTTP.
Compact close controls without bottom text banners|Phase 2|Desktop viewer 2.0.4 and trackpad 2.0.3; Windows consent is still enforced.
Session stop, approval expiry and normal close/reopen|Phase 2|Normal close can request fresh approval; Windows rejection/Stop retains cooldown.
Dynamic Notch-style capsule / live alerts|Source only|Proposed Phase 3; Nearbind promotion is disabled. A phone OS call capsule is not proof of this feature.
Notification access, app filtering and sync|Source only|Proposed Phase 3; full permission/privacy validation needed.
Call alerts and supported actions|Source only|Proposed Phase 3; OS/app permissions determine feasibility; no full calling/audio claim.
''',
'macOS companion — proposed Phase 4 [S5]': '''
Native SwiftUI/AppKit app and menu-bar support|Source only|Not a verified Nearbind release.
Local discovery, pairing and groups|Source only|Build and multi-platform physical tests required.
Clipboard monitor and history|Source only|Native reference implementation exists.
File/folder transfers and open/reveal/delete controls|Source only|Review permissions and actual action parity.
Dynamic Notch with clipboard/devices/transfers|Source only|Native UI requires runtime validation.
Media controls and browser bridge|Source only|Verify browser/desktop compatibility.
Android notification and call mirroring|Source only|Subject to Android access and supported actions.
Screen viewing and remote input|Source only|macOS capture/accessibility permissions and consent required.
Preferences, storage controls and uninstall tooling|Source only|Signing/notarization and cleanup tests needed.
Launch at login behavior|Source only|master retains behavior removed in dev; make an explicit integration decision.
''',
'iOS companion — proposed Phase 4 [S5]': '''
Native SwiftUI application|Source only|No verified iOS release build in this work.
Clipboard paste/send|Source only|iOS clipboard and foreground restrictions apply.
Photos picker and document import|Source only|Verify actual supported provider flows.
Local discovery, private pairing and groups|Source only|Review permissions, discovery loss and stored-admin fallback.
Photo and file transfers|Source only|Interoperability and storage behavior need tests.
Desktop viewing and touchpad|Source only|Requires iOS and desktop hardware tests.
ReplayKit phone screen broadcast|Source only|Extension setup, user consent and distribution review needed.
Live Activities / Dynamic Island UI|Source only|Device and OS support vary.
Call/notification presentation|Source only|Limited by iOS capabilities; do not promise Android-equivalent access.
''',
'Browser extension — proposed Phase 3 [S5]': '''
Connect browser media sessions to desktop|Source only|Desktop bridge remains deferred in Phase 2.
Detect playback and send session metadata|Source only|Browser-specific runtime checks required.
Relay supported playback commands|Source only|Verify each supported player/action.
Chromium and Firefox manifests and UI assets|Source only|Packaging/assets exist; Store distribution is not established.
''',
'Website and distribution [S1, S4, S5]': '''
Responsive website, feature and platform sections|Source only|Existing site source/marketing assets; live hosting is not established by code presence.
Interactive device/network preview|Source only|Website demonstration, not device interoperability evidence.
Phase story, feature cards, FAQ and privacy information|Source only|Update marketing to this actual phase split; verify hosted policy separately.
Download center and Android/Windows presentation|Source only|Validate live URLs and exact artifact versions before publishing.
iOS/macOS coming-soon presentation|Source only|Appropriate until Apple releases are verified.
Release metadata, notes and download feedback UI|Source only|Website source exists; confirm backend/live behavior where needed.
Windows EXE and MSIX distribution|Phase 1|Phase 1 Store publication owner-reported; Phase 2 update not submitted here.
Signed Android test APK and Play upload AAB|Phase 1|Release preparation followed initial debug testing. Current candidate is 2.0.4, code 7.
Store listing copy, logos, screenshots and privacy draft|Phase 1|Prepared assets do not prove current hosted policy or Store approval.
Versioning, build hashes and isolated release workspace|Phase 2|Phase 1 source remains isolated; phase-2 is the integration branch.
''',
}
counts=Counter();n=0
h('2. Complete feature checklist')
p('The phase column identifies the first current phase containing the feature. “Source only” rows are not enabled/released for Nearbind yet; see their proposed phase in the group heading or notes. Tick these only after implementing and approving their release inclusion.')
for category,raw in groups.items():
    sub(category)
    rows=[line.strip().split('|') for line in raw.strip().splitlines()]
    t=table(['Feature / inclusion checkbox','Phase / status','Notes / remaining work'],rows)
    t.autofit=False
    for row in t.rows:
        for c,w in zip(row.cells,[2.8,1.05,2.65]):c.width=Inches(w)
    for row,vals in zip(list(t.rows)[1:],rows):
        n+=1;counts[vals[1]]+=1
        check(vals[0],vals[1] in ('Phase 1','Phase 2'))
        node=d.paragraphs[-1]._p;cell=row.cells[0]
        cell._tc.remove(cell.paragraphs[0]._p);cell._tc.append(node)
        for z in cell.paragraphs:
            z.paragraph_format.space_after=Pt(4)
            for run in z.runs:run.font.size=Pt(10.5)

h('3. Work not implemented or released yet')
table(['Next work','Proposed phase / feasibility'],[
('Enable notch, media, browser bridge, notification filters and supported calls','Phase 3. Reference implementations exist; still requires integration, permissions/privacy review, player/app compatibility and physical tests.'),
('Release macOS and iOS companions','Phase 4. Requires Apple hardware, build/signing/distribution, OS permission behavior and cross-platform acceptance tests.'),
('Dedicated tray/startup and complete all-tab search','Phase 3 polish. Confirm actual current behavior before presenting as complete.'),
('Resumable/chunked large transfers beyond existing limits','Unscheduled proposal. Current multiple-file sends are not resumable sessions; Windows dispatch reads a complete file into memory.'),
('Persistent duplicate suppression across restart','Unscheduled proposal. Current broader transfer-ID deduplication is runtime state.'),
('Encrypted transport and off-network transfers','Unscheduled design work. Current local transport is HTTP; pairing is not proof of encrypted transport. Do not make encryption claims.'),
('Additional platform targets or monetization','Unscheduled; implementation and product requirements not established.')])
p('Do not rebuild features already delivered in Phase 2 under a future-phase label. Future screen/input work should focus on robustness, latency, supported devices and platform parity.')
h('4. Acceptance checklist before Phase 2 publication')
p('Checked implementation boxes above do not replace these acceptance checks. Keep the following unchecked until a dated result is recorded for the exact release package.')
for x in [
'Pair/reconnect/unpair on physical Windows and Android devices; verify manual IP and denied invitations.',
'Send text/links and paste both ways, including Unicode and multiple lines.',
'Send images, screenshots, camera photos and arbitrary documents; confirm automatic-sharing consent and off/on behavior.',
'Use multiple-file picker, Android share providers, Windows drag/drop and offline recipient recovery.',
'Exercise resend, open/reveal, clear/remove history and confirmed received-file deletion without deleting sent originals.',
'Verify admin/member roles and targeted/all-recipient relay with at least three physical devices.',
'Verify trackpad landscape/fullscreen, clicks, scroll, drag and keys on the phone; approve, stop, close and reopen.',
'Verify View desktop landscape/fullscreen and no bottom overlay on the phone; confirm screen capture and stop.',
'Verify phone projection start/stop, Android capture consent and foreground notification.',
'Check clean install, upgrade, uninstall, version/signing continuity and current privacy/listing accuracy.']:check(x)
table(['Release / devices','Result / issue','Tester / date'],[('________________','________________','________________') for _ in range(4)])
h('5. Reusable planning worksheet')
table(['Field','Fill in'],[(x,'________________________________') for x in ['Feature ID / name','Current phase / source evidence','Target phase and user outcome','Owner and dependencies','Permissions and privacy implications','Acceptance criteria and supported devices','Build/commit and artifact hash','Test result / unresolved issue','Release decision and date']])
for x in ['Scope approved','Implemented and enabled','Physical acceptance passed','Listing/privacy updated','Release approved']:check(x)
h('6. Sources and maintenance')
p('[S1] E:\\NearBind\\phase-1\\README.md and the owner’s reports: Phase 1 scope, local testing and reported Windows Store publication. Older debug-signing/version text is historical.')
p('[S2] E:\\NearBind\\phase-2\\desktop\\server.js and public/index.html: current capability gates, file/group routes, remote sessions and UI. Notifications/media/notch minimization remain blocked; phone projection is enabled.')
p('[S3] E:\\NearBind\\phase-2\\android\\app\\src\\main: manifest, MainActivity, ClipSyncService, MediaAutoShare, transfer/pairing classes, PhoneShare and screen/input activities. Current Android version is 2.0.4, code 7.')
p('[S4] E:\\NearBind\\phase-2\\docs\\VERIFICATION.json and PHASE-2-HANDOVER.md: recorded automated checks, artifact versions and physical-test limitations. The most recent Android-only layout change does not require reinstalling Windows 2.0.3.')
p('[S5] Owner-supplied inventory, earlier branch review, and docs/DEV-REVIEW.md with dev-source-inventory.json: broad Apple, extension and website reference coverage. These entries are deliberately marked Source only rather than release-ready.')
link('Phase 2 snapshot','https://github.com/chandradeepkumar16/ClipShare/tree/4e32622')
p('For every release: update the phase/status row, record the source commit and package versions, attach physical test results, and append a revision. Keep earlier document versions as historical snapshots. No app build or device test was run solely for this documentation update.')
table(['Revision','Change'],[('1.0 / 29 Dec 2026','Original Phase 1 baseline and proposed roadmap; retained as a backup.'),('2.0 / 29 Dec 2026','Reconciled owner inventory with actual Phase 1 and Phase 2 implementation; future groups remain proposed.')])

# Keep each feature/decision row intact when it flows onto the next page.
for tbl in d.tables:
    for row in tbl.rows:
        props=row._tr.get_or_add_trPr()
        props.append(OxmlElement('w:cantSplit'))
output=OUT/'Nearbind-Feature-Inventory-and-Release-Planner.docx'
d.save(output)
original=Path(r'E:\NearBind\phase-1\documentation\Nearbind-Feature-Inventory-and-Release-Planner.docx')
backup=original.with_name('Nearbind-Feature-Inventory-and-Release-Planner-v1.docx')
if not backup.exists():shutil.copy2(original,backup)
shutil.copy2(output,original)
print({'features':n,'status_counts':dict(counts),'checkboxes':counter,'updated':str(original),'copy':str(output)})
