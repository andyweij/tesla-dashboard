MIT upstream misakatao/TeslaBLEKeyKit commit e186c5a2ade352b719cb53b92599619f2556b841. The original LICENSE applies.
Local differences: iOS 15 deployment, SwiftProtobuf pinned at 1.33.3, lock shim, no raw diagnostics, bounded BLE connect/write and infotainment session start, and only drive/charge data exposed to the app. Added no vehicle-control commands. Generated protobuf schemas remain intact so response fields retain their original wire IDs.

BLEConnection: before scanning, attach to a vehicle the phone already holds a system-level link to (retrieveConnectedPeripherals, matched by the VIN-derived name), since iOS omits such peripherals from scan results. Scanning allows duplicate reports and falls back to the peripheral name, so a local name that arrives only in a later packet or scan response is still matched; discoveries after a match are ignored.

BLE reads (v0.1.4): oversized frames are dropped like Tesla's Go SDK instead of ending the receive stream; the dashboard requests one vehicle-data category per message (drive, charge); session setup surfaces a refusal reply instead of waiting indefinitely.

Compressed replies (v0.1.5): GetVehicleData requests set RoutableMessage flag bit 4 (supports zlib, following yoziru/tesla-ble; not in Tesla's published protocol). An infotainment reply with bit 3 (compressed) is inflated only after AES-GCM verification, bounded to 4096 bytes with an Adler-32 check (ZlibReply.swift). Unauthenticated replies flagged as compressed are dropped.

Background reconnect (v0.9.6): BLEConnection takes an optional known peripheral identifier and connects to it directly (retrievePeripherals), since iOS reports no results in the background for a scan without service UUIDs. The scan still runs alongside; a match with a different identifier replaces the pending connection. Callbacks from a replaced peripheral are ignored.

Writes (v0.9.7): an unacknowledged write closes the link after 8 seconds instead of 3.
