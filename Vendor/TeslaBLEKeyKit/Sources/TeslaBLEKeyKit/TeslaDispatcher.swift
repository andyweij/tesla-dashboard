import Foundation
import SwiftProtobuf
#if !COCOAPODS
import TeslaBLEKeyKitCore
#endif
#if !COCOAPODS
import TeslaBLEKeyKitCrypto
#endif

final class TeslaDispatcher {
    private static let addressLength = 16
    private static let uuidLength = 16
    private static let defaultExpiration: TimeInterval = 5
    
    private let connector: VehicleConnector
    private let privateKey: TeslaPrivateKey?
    private let nonceMode: AESGCMNonceMode
    private let address: Data
    
    private let lock = NSLock()
    private var listenTask: Task<Void, Never>?
    private var sessions: [TeslaDomain: DomainSessionState] = [:]
    private var handlers: [ReceiverKey: ResponseReceiver] = [:]
    
    init(
        connector: VehicleConnector,
        privateKey: TeslaPrivateKey?,
        nonceMode: AESGCMNonceMode
    ) throws {
        self.connector = connector
        self.privateKey = privateKey
        self.nonceMode = nonceMode
        self.address = try ByteUtilities.randomData(count: Self.addressLength)
    }
    
    func start() {
        lock.dashWithLock {
            guard listenTask == nil else { return }
            Log.info("Dispatcher started")
            listenTask = Task { [weak self] in
                await self?.listen()
            }
        }
    }

    func stop() {
        let task = lock.dashWithLock { () -> Task<Void, Never>? in
            let task = listenTask
            listenTask = nil
            return task
        }
        task?.cancel()
        Log.info("Dispatcher stopped")
    }
    
    func startSession(domain: TeslaDomain, timeout: TimeInterval) async throws {
        guard let privateKey else {
            throw TeslaError.missingPrivateKey
        }
        let session = sessionState(for: domain, privateKey: privateKey)
        if session.isReady {
            Log.debug("Session already ready for domain \(domain)")
            return
        }

        Log.info("Starting session for domain \(domain)")
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let receiver = try await requestSessionInfo(domain: domain, publicKey: privateKey.publicKey)
            defer { receiver.close() }

            do {
                let reply = try await receiver.messages().firstValue(timeout: connector.retryInterval)
                if session.isReady {
                    Log.info("Session established for domain \(domain)")
                    return
                }
                // A refusal (e.g. unknown key) carries no valid session info; waiting would hang forever.
                if let refusal = protocolError(from: reply) { throw refusal }
                throw TeslaError.timeout
            } catch {
                if !shouldRetry(error) {
                    if session.isReady {
                        Log.info("Session established for domain \(domain)")
                        return
                    }
                    if (error as? TeslaError) == .timeout {
                        Log.debug("Session handshake timeout, retrying domain \(domain)")
                        continue
                    }
                    Log.error("Session setup failed for domain \(domain):", Log.errorSummary(error))
                    throw error
                }
                Log.debug("Session handshake retrying for domain \(domain)")
            }

            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: UInt64(connector.retryInterval * 1_000_000_000))
        }
        throw TeslaError.timeout
    }
    
    func send(
        _ message: UniversalMessage_RoutableMessage,
        auth: AuthMethod,
        timeout: TimeInterval
    ) async throws -> ResponseReceiver {
        guard lock.dashWithLock({ listenTask != nil }) else {
            throw TeslaError.notConnected
        }

        var command = message
        let domain = command.toDestination.domain
        guard domain != .broadcast else {
            throw TeslaError.malformedResponse("cannot send without a destination domain")
        }

        let uuid = try ByteUtilities.randomData(count: Self.uuidLength)
        let routingAddress: Data
        var receiverUUID = Data()
        if domain == .vehicleSecurity {
            routingAddress = try ByteUtilities.randomData(count: Self.addressLength)
        } else {
            routingAddress = address
            receiverUUID = uuid
        }

        command.uuid = uuid
        command.fromDestination.routingAddress = routingAddress

        if auth != .none {
            let session = lock.dashWithLock { sessions[domain] }
            guard let session, session.isReady else {
                throw TeslaError.noSession(domain)
            }
            try session.authorize(
                message: &command,
                method: auth,
                expiresIn: timeout > 0 ? timeout : Self.defaultExpiration
            )
        }

        let requestID = lock.dashWithLock { sessions[domain]?.requestID(for: command) } ?? Data()
        let key = ReceiverKey(address: routingAddress, uuid: receiverUUID, domain: domain)
        let receiver = ResponseReceiver(key: key, requestID: requestID, dispatcher: self)
        lock.dashWithLock {
            handlers[key] = receiver
        }

        do {
            let bytes = try command.serializedData()
            Log.debug("Sending to domain \(domain), auth=\(auth), \(Log.dataSummary(bytes))")
            try await connector.send(bytes)
            return receiver
        } catch {
            close(receiver)
            throw error
        }
    }
    
    func close(_ receiver: ResponseReceiver) {
        lock.dashWithLock {
            handlers.removeValue(forKey: receiver.key)
        }
    }
    
    private func requestSessionInfo(domain: TeslaDomain, publicKey: Data) async throws -> ResponseReceiver {
        var request = UniversalMessage_RoutableMessage()
        request.toDestination.domain = domain
        request.sessionInfoRequest.publicKey = publicKey
        return try await send(request, auth: .none, timeout: Self.defaultExpiration)
    }
    
    private func listen() async {
        for await bytes in connector.receiveMessages() {
            if Task.isCancelled { return }
            do {
                let message = try UniversalMessage_RoutableMessage(serializedBytes: bytes)
                process(message)
            } catch {
                Log.debug("Failed to parse inbound message:", Log.errorSummary(error))
                continue
            }
        }
    }

    private func process(_ inbound: UniversalMessage_RoutableMessage) {
        var message = inbound
        guard let key = receiverKey(for: message) else {
            return
        }

        guard let handler = lock.dashWithLock({ handlers[key] }) else {
            Log.debug("No handler for domain \(key.domain), dropping message")
            return
        }

        checkForSessionUpdate(message: message, handler: handler)

        // A fault reply (e.g. RESPONSE_MTU_EXCEEDED, teslamotors/vehicle-command#472) does not pass
        // response authentication. Hand it to the waiter so the caller sees the fault code instead of
        // a silent timeout. It carries no vehicle data, so nothing unauthenticated is shown as data.
        if message.signedMessageStatus.signedMessageFault.rawValue != 0 {
            message.signatureData = Signatures_SignatureData()
            message.payload = nil
            handler.yield(message)
            return
        }

        do {
            if case .aesGcmResponseData? = message.signatureData.sigType {
                let session = lock.dashWithLock { sessions[key.domain] }
                guard let session else {
                    throw TeslaError.noSession(key.domain)
                }
                let counter = try session.decrypt(message: &message, requestID: handler.requestID)
                if !handler.antiReplay.update(counter) {
                    Log.fault("Replayed response detected, counter=\(counter), domain \(key.domain)")
                    throw TeslaError.replayedResponse
                }
                // Inflate only what AES-GCM has just verified (the flags are authenticated metadata).
                if key.domain == .infotainment, message.flags & ZlibReply.compressedFlag != 0 {
                    guard let inflated = ZlibReply.inflate(message.protobufMessageAsBytes) else {
                        throw TeslaError.malformedResponse("compressed reply could not be inflated")
                    }
                    message.protobufMessageAsBytes = inflated
                }
            } else if message.flags & ZlibReply.compressedFlag != 0 {
                throw TeslaError.malformedResponse("unauthenticated compressed reply")
            }
            handler.yield(message)
        } catch {
            Log.error("Process response failed for domain \(key.domain):", Log.errorSummary(error))
            return
        }
    }
    
    private func receiverKey(for message: UniversalMessage_RoutableMessage) -> ReceiverKey? {
        let domain = message.fromDestination.domain
        var uuid = Data()
        if domain != .vehicleSecurity {
            guard message.requestUuid.count == Self.uuidLength else {
                return nil
            }
            uuid = message.requestUuid
        }
        let address = message.toDestination.routingAddress
        guard address.count == Self.addressLength else {
            return nil
        }
        return ReceiverKey(address: address, uuid: uuid, domain: domain)
    }
    
    private func checkForSessionUpdate(
        message: UniversalMessage_RoutableMessage,
        handler: ResponseReceiver
    ) {
        guard case .sessionInfo(let encodedInfo)? = message.payload else {
            return
        }
        guard !handler.expired(maxLatency: connector.allowedLatency) else {
            Log.debug("Session info arrived but handler expired")
            return
        }
        guard case .sessionInfoTag(let sessionInfoTag)? = message.signatureData.sigType else {
            return
        }

        // The vehicle answers an unknown key with session info whose status is KEY_NOT_ON_WHITELIST.
        // Never treat that as an established session; startSession reports it as keyNotPaired.
        if let info = try? Signatures_SessionInfo(serializedBytes: encodedInfo), info.status != .ok {
            Log.info("Session info refused, status=\(info.status)")
            return
        }

        let domain = handler.key.domain
        guard let session = lock.dashWithLock({ sessions[domain] }) else {
            return
        }

        do {
            try session.processHello(
                challenge: message.requestUuid,
                encodedInfo: encodedInfo,
                tag: sessionInfoTag.tag
            )
            Log.info("Session info processed for domain \(domain)")
        } catch {
            Log.error("Session info processing failed for domain \(domain):", Log.errorSummary(error))
            return
        }
    }
    
    private func sessionState(for domain: TeslaDomain, privateKey: TeslaPrivateKey) -> DomainSessionState {
        lock.dashWithLock {
            if let session = sessions[domain] {
                return session
            }
            let session = DomainSessionState(
                privateKey: privateKey,
                vin: connector.vin,
                nonceMode: nonceMode
            )
            sessions[domain] = session
            return session
        }
    }
}
