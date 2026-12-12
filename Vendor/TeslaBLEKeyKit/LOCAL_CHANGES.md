MIT upstream misakatao/TeslaBLEKeyKit commit e186c5a2ade352b719cb53b92599619f2556b841. The original LICENSE applies.
Local differences: iOS 15 deployment, SwiftProtobuf pinned at 1.33.3, lock shim, no raw diagnostics, bounded BLE connect/write and infotainment session start, and only drive/charge data exposed to the app. Added no vehicle-control commands. Generated protobuf schemas remain intact so response fields retain their original wire IDs.

BLEConnection: before scanning, attach to a vehicle the phone already holds a system-level link to (retrieveConnectedPeripherals, matched by the VIN-derived name), since iOS omits such peripherals from scan results. Scanning allows duplicate reports and falls back to the peripheral name, so a local name that arrives only in a later packet or scan response is still matched; discoveries after a match are ignored.

BLE reads (v0.1.4): oversized frames are dropped like Tesla's Go SDK instead of ending the receive stream; the dashboard requests one vehicle-data category per message (drive, charge); session setup surfaces a refusal reply instead of waiting indefinitely.
