import Foundation
import Network

/// Liaison avec le serveur public PeerJS : même protocole que la page web ChienCam.
final class Signal {
    var onOpen: () -> Void = {}
    var onDown: (String) -> Void = { _ in }
    var onMessage: ([String: Any]) -> Void = { _ in }

    private let url: URL
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var generation = 0
    private var beat: Timer?
    private var opened = false
    private var stopped = false
    private var lastSign = Date()
    private var ticks = 0
    private let monitor = NWPathMonitor()
    private var lastPath = ""

    init(peerID: String, token: String) {
        var c = URLComponents(string: "wss://0.peerjs.com/peerjs")!
        c.queryItems = [.init(name: "key", value: "peerjs"), .init(name: "id", value: peerID),
                        .init(name: "token", value: token), .init(name: "version", value: "1.5.4")]
        url = c.url!
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 86_400
        session = URLSession(configuration: cfg)
    }

    func start() {
        monitor.pathUpdateHandler = { [weak self] p in
            guard let self, p.status == .satisfied else { return }
            let name = p.availableInterfaces.first?.name ?? ""
            if !self.lastPath.isEmpty && name != self.lastPath { self.connect() } // Wi-Fi <-> 5G
            self.lastPath = name
        }
        monitor.start(queue: .main)
        beat = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        connect()
    }

    func stop() {
        stopped = true; generation += 1
        beat?.invalidate(); monitor.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    private func connect() {
        guard !stopped else { return }
        generation += 1; opened = false; lastSign = Date()
        task?.cancel(with: .goingAway, reason: nil)
        let t = session.webSocketTask(with: url)
        t.maximumMessageSize = 4 << 20
        task = t
        t.resume()
        receive(t, generation)
    }

    private func reconnect(_ why: String) {
        guard !stopped else { return }
        generation += 1; opened = false; lastSign = Date()
        let g = generation
        onDown(why)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.generation == g else { return }
            self.connect()
        }
    }

    private func receive(_ t: URLSessionWebSocketTask, _ g: Int) {
        t.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.generation == g else { return }
                switch result {
                case .failure: self.reconnect("Connexion internet perdue")
                case .success(let m):
                    self.lastSign = Date()
                    var data: Data?
                    switch m {
                    case .string(let s): data = s.data(using: .utf8)
                    case .data(let d): data = d
                    @unknown default: break
                    }
                    if let data, let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { self.handle(j) }
                    if self.generation == g { self.receive(t, g) }
                }
            }
        }
    }

    private func handle(_ j: [String: Any]) {
        switch j["type"] as? String {
        case "OPEN": opened = true; onOpen()
        case "ID-TAKEN": reconnect("Ce code est déjà utilisé par une autre Station")
        case "ERROR", "INVALID-KEY": reconnect("Serveur de liaison indisponible")
        default: onMessage(j)
        }
    }

    private func tick() {
        guard let t = task, !stopped else { return }
        ticks += 1
        if opened {
            send(["type": "HEARTBEAT"])
            if ticks % 4 == 0 {
                let g = generation
                t.sendPing { [weak self] e in
                    DispatchQueue.main.async { if e == nil, let self, self.generation == g { self.lastSign = Date() } }
                }
            }
        }
        if Date().timeIntervalSince(lastSign) > (opened ? 60 : 20) { reconnect("Pas de réponse du réseau") }
    }

    func send(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
        task?.send(.string(s)) { _ in }
    }
}
