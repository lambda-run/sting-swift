#if os(macOS)
    import Foundation
    import Network
    import StingProtocol

    /// Only the loopback interface is bound. State is checked before accepting a callback.
    actor OAuthLoopback {
        private var listener: NWListener?
        private var ready: CheckedContinuation<URL, Error>?
        private var pending: CheckedContinuation<[String: String], Error>?
        private var outcome: Result<[String: String], Error>?
        private let state: String
        init(state: String) { self.state = state }
        func start() async throws -> URL {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let listener = try NWListener(using: params, on: .any)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self] state in Task { await self?.changed(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let target = self else {
                    connection.cancel()
                    return
                }
                connection.start(queue: .global(qos: .userInitiated))
                Self.read(connection, buffer: Data()) { values, connection in
                    Task { await target.received(values, connection: connection) }
                }
            }
            let timeout = Task {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { self.failIfStarting() }
            }
            defer { timeout.cancel() }
            return try await withCheckedThrowingContinuation {
                ready = $0
                listener.start(queue: .global(qos: .userInitiated))
            }
        }
        private func failIfStarting() {
            if ready != nil {
                finish(
                    .failure(
                        WorkspaceError.invalid(
                            "The local sign-in callback did not start. Please try again.")))
            }
        }
        private func changed(_ state: NWListener.State) {
            switch state {
            case .ready:
                if let port = listener?.port,
                    let url = URL(string: "http://127.0.0.1:\(port.rawValue)/auth/callback")
                {
                    ready?.resume(returning: url)
                    ready = nil
                }
            case .failed(let error):
                finish(
                    .failure(
                        WorkspaceError.invalid(
                            "Could not start the local sign-in callback: \(error.localizedDescription)"
                        )))
            default: break
            }
        }
        private func received(_ values: [String: String], connection: NWConnection) {
            let valid = values["state"] == state
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let logo = Bundle.main.url(forResource: "StingAvatar", withExtension: "png").flatMap {
                try? Data(contentsOf: $0)
            }
            let body = OAuthCallbackPage.html(
                status: valid ? (values["error"] == nil ? .received : .declined) : .invalid,
                nonce: nonce, logoPNG: logo)
            let status = valid ? "200 OK" : "400 Bad Request"
            let response =
                "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'nonce-\(nonce)'; base-uri 'none'; frame-ancestors 'none'\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(
                content: Data(response.utf8),
                completion: .contentProcessed { _ in connection.cancel() })
            if valid { finish(.success(values)) }
        }
        func wait() async throws -> [String: String] {
            if let outcome { return try outcome.get() }
            return try await withCheckedThrowingContinuation { pending = $0 }
        }
        func cancel() {
            finish(.failure(WorkspaceError.invalid("Sign-in was cancelled or timed out")))
        }
        private func finish(_ result: Result<[String: String], Error>) {
            guard outcome == nil else { return }
            outcome = result
            if case .failure(let error) = result {
                ready?.resume(throwing: error)
                ready = nil
            }
            pending?.resume(with: result)
            pending = nil
            listener?.cancel()
            listener = nil
        }
        private nonisolated static func read(
            _ connection: NWConnection, buffer: Data,
            completion: @escaping @Sendable ([String: String], NWConnection) -> Void
        ) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
                data, _, done, error in
                var buffer = buffer
                if let data { buffer.append(data) }
                if buffer.count > 16384 || error != nil {
                    connection.cancel()
                    return
                }
                let text = String(decoding: buffer, as: UTF8.self)
                guard text.contains("\r\n\r\n") else {
                    if done {
                        connection.cancel()
                    } else {
                        read(connection, buffer: buffer, completion: completion)
                    }
                    return
                }
                let parts = text.components(separatedBy: "\r\n")[0].split(separator: " ")
                guard parts.count >= 2, parts[0] == "GET",
                    let url = URLComponents(string: "http://127.0.0.1" + parts[1]),
                    url.path == "/auth/callback"
                else {
                    connection.cancel()
                    return
                }
                var values: [String: String] = [:]
                for item in url.queryItems ?? [] {
                    if values[item.name] != nil {
                        connection.cancel()
                        return
                    }
                    values[item.name] = item.value ?? ""
                }
                completion(values, connection)
            }
        }
    }

#endif
