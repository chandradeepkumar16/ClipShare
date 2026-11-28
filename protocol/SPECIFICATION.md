# ClipShare Protocol Specification

## 1. Overview
ClipShare is a decentralized local area network (LAN) clipboard and text sharing protocol. It allows any device on the same local Wi-Fi network (Android, Windows, macOS, Linux, iOS) to discover peers and transfer copied text securely without needing an external cloud server.

## 2. Discovery Mechanism: mDNS / DNS-SD
- **Service Type**: `_clipshare._tcp.local`
- **Default Port**: `52520` (fallback to dynamic open port)
- **TXT Record Attributes**:
  - `id`: Unique device identifier (UUID string)
  - `name`: User-friendly device name (e.g. `Chand's Galaxy`, `Workstation PC`)
  - `os`: Platform tag (`android`, `windows`, `macos`, `linux`, `ios`)
  - `port`: Port number on which the HTTP server is listening
  - `v`: Protocol version (default `1`)

## 3. Communication Endpoints (HTTP REST)
All communications occur over standard HTTP JSON:

### `GET /api/ping`
- **Response**: `200 OK`
  ```json
  {
    "status": "ok",
    "id": "device-uuid",
    "name": "Workstation PC",
    "os": "windows",
    "version": 1
  }
  ```

### `POST /api/clipboard`
- **Request Body**:
  ```json
  {
    "text": "The copied clipboard content",
    "senderId": "device-uuid",
    "senderName": "Chand's Galaxy",
    "timestamp": 1774009000000
  }
  ```
- **Response**: `200 OK`
  ```json
  {
    "status": "received",
    "bytes": 28
  }
  ```

### `GET /api/devices`
Returns the list of currently discovered active peers on the same network.
