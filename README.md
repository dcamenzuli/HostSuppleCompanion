# Supple Companion Host

This service stores the shared Supple Companion app data on a Windows machine on a local network. It is used by the Remote Supple Companion app on Windows and Android.

The service listens for HTTP requests on a local network port, checks a bearer token, and reads or writes one JSON data file. It runs as a Windows service and starts automatically with Windows.

## Install

Run `HostSuppleCompanion-Setup-0.2.2.exe` on the Windows host machine. Setup needs administrator rights.

Setup does these jobs:

- Installs the host service in `C:\Program Files\Supple Companion Host`.
- Creates the configuration and data files in `C:\ProgramData\SuppleCompanionHost`.
- Generates a random access token and writes the connection details to `connection.txt` in the same folder.
- Registers the `SuppleCompanionHost` Windows service and starts it.
- Adds a Windows firewall rule for TCP port `47832` on private and domain networks.

The finish page has an option to open `connection.txt`. It contains the URL and token to enter in the companion app.

Uninstalling removes the service, the program files and the firewall rule. The files in `C:\ProgramData\SuppleCompanionHost` stay in place so data is not lost.

## Check the host

Setup installs `Host_Checker.ps1` in `C:\Program Files\Supple Companion Host`. Run it from an administrator PowerShell on the host to check the config, service, listener, firewall rule, LAN address and HTTP API.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\Supple Companion Host\Host_Checker.ps1"
```

From a client PC, pass the host URL and token:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Host_Checker.ps1 -HostUrl "http://192.168.1.50:47832" -Token "YOUR_TOKEN"
```

The script prints `[OK]`, `[WARN]` and `[FAIL]` lines, shows recent host log lines and service events, and ends with a numbered list of recommended fixes. The exit code is `0` when no failures are found and `1` when a failure is found.

## Files

`C:\ProgramData\SuppleCompanionHost\config.json` holds the bind address, port, data file path and token.

```json
{
  "bind": "0.0.0.0",
  "port": 47832,
  "dataFile": "C:\\ProgramData\\SuppleCompanionHost\\companion-data.json",
  "token": "generated-token"
}
```

`companion-data.json` holds the shared app data. It is written through a temporary file and then renamed so a partial write cannot replace a good file.

`connection.txt` lists the URL, token and file paths for the app setup screen.

`host.log` records service start, stop, save and error events.

`C:\Program Files\Supple Companion Host\Host_Checker.ps1` runs the connection checks described above.

## Command line use

The installed program is a Windows service, but it also has console commands for setup and checks.

```powershell
& "C:\Program Files\Supple Companion Host\supple-companion-host.exe" show
& "C:\Program Files\Supple Companion Host\supple-companion-host.exe" init --data-dir "D:\CompanionData" --port 47832
& "C:\Program Files\Supple Companion Host\supple-companion-host.exe" console
```

`show` prints the connection details. `init` creates or updates the configuration and connection files. `console` runs the HTTP service in the current window until Ctrl+C is pressed.

After changing the port or data folder, restart the service:

```powershell
sc.exe stop SuppleCompanionHost
sc.exe start SuppleCompanionHost
```

If the port changes, update or add the Windows firewall rule for the new port.

The host folder can also be moved for testing with the `SUPPLE_HOST_DIR` environment variable.

## HTTP API

All store routes need an `Authorization: Bearer <token>` header. The token comes from `config.json` or `connection.txt`.

### `GET /health`

Returns service status without the token.

```json
{ "ok": true, "service": "Supple Companion Host", "version": "0.2.2" }
```

### `GET /api/v1/ping`

Returns the same status with the token. The app uses this to test a connection.

### `GET /api/v1/store`

Returns the current store wrapper. A missing data file returns revision `0` and a null document.

```json
{
  "revision": 4,
  "updatedAt": "2026-12-24T13:30:00Z",
  "document": {
    "schema": 1,
    "characters": [],
    "tombstones": []
  }
}
```

### `PUT /api/v1/store`

Body:

```json
{
  "baseRevision": 4,
  "document": {
    "schema": 1,
    "characters": [],
    "tombstones": []
  }
}
```

If `baseRevision` matches the stored revision, the host writes the document, increases the revision and returns the new wrapper. If it does not match, the host returns HTTP `409` with the current wrapper in a `current` field. The app then merges and retries.

### `POST /api/v1/import`

Imports an existing `companion-data.json` from an app-data folder. The body holds the expected revision and the file contents. The file may be a host wrapper with a `document` field or a direct document with a `characters` list.

```json
{
  "baseRevision": 0,
  "data": {
    "revision": 3,
    "updatedAt": "2026-12-24T03:00:00.000Z",
    "document": {
      "schema": 1,
      "characters": [],
      "tombstones": []
    }
  }
}
```

The host validates the document, checks `baseRevision`, writes the new revision and returns the wrapper. Revision conflicts return HTTP `409` with the current wrapper in a `current` field. Bad data returns HTTP `400`.

Requests larger than 32 MiB are rejected.

## Network notes

The host binds to `0.0.0.0` by default, so other devices on the same local network can reach it at `http://<host-ip>:47832`. Only allow the port on trusted networks. The token is the only access check, so do not forward the port from the internet. Use a VPN or tunnel if access away from home is needed later.
