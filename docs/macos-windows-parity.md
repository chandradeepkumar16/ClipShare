# macOS and Windows parity

| Capability | Current Windows implementation | macOS reference | Verification |
|---|---|---|---|
| Text clipboard change detection | Persistent sequence-number monitor, 300 ms checks | Pasteboard change count watcher, 1 s checks | Windows monitor started in packaged EXE; cross-device copy pending |
| Clipboard HTTP contract | `/api/clipboard` JSON, verified write, `status:received`, `bytes` | Same endpoint and acknowledgement | Windows outgoing protocol test passed; physical receive pending |
| Echo suppression | Incoming write marked before local watcher sees it | Incoming and local-origin tracking | Code path reviewed; physical loop test pending |
| Peer discovery | Bonjour plus one guarded subnet fallback | Bonjour plus guarded periodic subnet sweep | One Windows scan start observed; physical peers pending |
| Device identity | Persistent UUID from `/api/ping` | Persistent UUID from `/api/ping` | Source and API reviewed |
| Manual IP | All three candidate ports or explicit `ip:port` | All candidate ports or explicit port | Source reviewed; real peer pending |
| Device online state | Three failed liveness probes remove peer | Failed probe counts remove peer | Source reviewed |
| Clipboard history | Local and received events in shared server endpoint; dashboard localStorage persists display | View model and persistence store | Source reviewed; receive UI pending |
| Recent photos | Shared server list, refresh and clear endpoints | View model photo refresh | Endpoints and handlers reviewed; transfer pending |
| Notch | WPF process reads same server state, with ready handshake and restore | AppKit/SwiftUI overlay reads same view model | Open, repeat click, and restore passed on Windows |
| Media | Cached service state shared by dashboard and notch | Cached view model state | Excess process issue fixed; action latency pending |
| Startup | GUI subsystem EXE and Edge app window | Native macOS app bundle | PE subsystem and API startup verified |
| Debug launch | `npm start` provides console logs | Xcode/Console logging | Source reviewed |

Windows uses a separate WPF process for its notch and PowerShell for access to Windows clipboard/media APIs. macOS uses AppKit, SwiftUI, and `NSPasteboard`. Windows subnet sweeps are intentionally less frequent than the current Mac implementation to avoid unnecessary LAN traffic and CPU usage. Some dashboard content still polls cached API state rather than receiving push events. This is an implementation difference, and full visual/interaction parity has not been claimed without laptop and Mac testing.
