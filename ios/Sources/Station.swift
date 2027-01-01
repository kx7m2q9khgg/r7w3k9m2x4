import AVFoundation
import CryptoKit
import SwiftUI
import UserNotifications
import WebRTC

struct Entry: Identifiable { let id = UUID(); let time = Date(); let text: String }

final class Station: ObservableObject {
    enum Light { case off, wait, ready, live, bad }

    @Published var running = false
    @Published var status = ""
    @Published var light = Light.off
    @Published var level = 0.0
    @Published var log: [Entry] = []
    @Published var topic = ""
    @Published var problem: String?
    @Published var listening = false
    @Published var sensitivity = UserDefaults.standard.object(forKey: "cc_sens") as? Double ?? 5 {
        didSet { UserDefaults.standard.set(sensitivity, forKey: "cc_sens") }
    }
    @Published var push = UserDefaults.standard.object(forKey: "cc_ntfy") as? Bool ?? true {
        didSet { UserDefaults.standard.set(push, forKey: "cc_ntfy") }
    }

    private let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let f = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        let o = RTCPeerConnectionFactoryOptions()
        o.ignoreLoopbackNetworkAdapter = false // la boucle locale du micro marche même sans réseau
        f.setOptions(o)
        return f
    }()
    private var ice: [RTCIceServer] = []
    private var signal: Signal?
    private var links: [String: Link] = [:]
    private var mic: RTCAudioTrack?
    private var video: RTCVideoTrack?
    private var videoSource: RTCVideoSource?
    private var camera: RTCCameraVideoCapturer?
    private var cameraOn = false
    private var front = false
    private var loop: [Link] = []
    private var meter: Timer?
    private var energy = 0.0, duration = 0.0
    private var micSeen = Date(), lastAlert = Date.distantPast
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []

    // MARK: marche / arrêt

    func start(code: String, relay: String) {
        guard !running else { return }
        problem = nil
        guard code.count >= 6 else { problem = "Le code secret doit faire au moins 6 caractères."; return }
        AVAudioSession.sharedInstance().requestRecordPermission { ok in
            DispatchQueue.main.async {
                guard ok else { self.problem = "Micro refusé. Autorise-le dans Réglages > Apps > ChienCam."; return }
                self.begin(code: code, relay: relay)
            }
        }
    }

    private func begin(code: String, relay: String) {
        guard !running else { return }
        do { try openAudio() } catch { problem = "Le micro ne démarre pas : \(error.localizedDescription)"; return }
        running = true; log = []; micSeen = Date(); energy = 0; duration = 0
        set("Connexion…", .wait)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        AVCaptureDevice.requestAccess(for: .video) { _ in }

        let h = SHA256.hash(data: Data(("chiencam:" + code).utf8)).map { String(format: "%02x", $0) }.joined()
        let peerID = "cc" + h.prefix(30)
        topic = "chiencam-" + h.dropFirst(32).prefix(20)
        ice = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"])]
        if !relay.isEmpty {
            ice.append(RTCIceServer(urlStrings: ["turn:global.relay.metered.ca:80", "turn:global.relay.metered.ca:80?transport=tcp",
                                                 "turn:global.relay.metered.ca:443", "turns:global.relay.metered.ca:443?transport=tcp"],
                                    username: "27a8e3733e143d0ed468234b", credential: relay))
        }

        mic = factory.audioTrack(with: factory.audioSource(with: noConstraints), trackId: "mic")
        let vs = factory.videoSource()
        videoSource = vs
        video = factory.videoTrack(with: vs, trackId: "cam")
        camera = RTCCameraVideoCapturer(delegate: vs)
        openLoop()

        let token = UserDefaults.standard.string(forKey: "cc_token") ?? UUID().uuidString
        UserDefaults.standard.set(token, forKey: "cc_token")
        let s = Signal(peerID: peerID, token: token)
        s.onOpen = { [weak self] in self?.refresh(online: true) }
        s.onDown = { [weak self] why in self?.refresh(online: false, why: why) }
        s.onMessage = { [weak self] j in self?.receive(j) }
        signal = s
        s.start()

        meter = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.measure() }
        observe()
    }

    func stop() {
        running = false; listening = false; level = 0
        meter?.invalidate(); signal?.stop(); signal = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        links.values.forEach { $0.close() }; links = [:]
        loop.forEach { $0.close() }; loop = []
        stopCamera()
        mic = nil; video = nil; videoSource = nil; camera = nil
        let a = RTCAudioSession.sharedInstance()
        a.isAudioEnabled = false
        a.lockForConfiguration(); try? a.setActive(false); a.unlockForConfiguration()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        set("", .off)
    }

    private func set(_ t: String, _ l: Light) { status = t; light = l }
    private var online = false, why = ""
    private func refresh(online o: Bool, why w: String = "") { online = o; why = w; refresh() }
    private func refresh() {
        guard running else { return }
        if listening { set("Quelqu'un écoute en direct", .live) }
        else if online { set("Prête. Tu peux verrouiller l'iPhone", .ready) }
        else { set(why.isEmpty ? "Connexion…" : why + ", nouvel essai…", why.isEmpty ? .wait : .bad) }
    }
    private func note(_ t: String) { log.insert(Entry(text: t), at: 0); if log.count > 60 { log.removeLast() } }

    // MARK: micro

    private func openAudio() throws {
        let c = RTCAudioSessionConfiguration.webRTC()
        c.category = AVAudioSession.Category.playAndRecord.rawValue
        c.mode = AVAudioSession.Mode.videoChat.rawValue
        c.categoryOptions = [.mixWithOthers, .defaultToSpeaker]
        RTCAudioSessionConfiguration.setWebRTC(c)
        let a = RTCAudioSession.sharedInstance()
        a.useManualAudio = true
        a.lockForConfiguration(); defer { a.unlockForConfiguration() }
        try a.setConfiguration(c, active: true)
        a.isAudioEnabled = true
    }

    /// Le micro tourne en permanence grâce à une liaison interne : c'est ce qui garde l'app
    /// vivante écran verrouillé, et ce qui permet d'écouter sans toucher au téléphone.
    private func openLoop() {
        loop.forEach { $0.close() }; loop = []
        guard let mic,
              let a = Link(peer: "", id: "a", isMedia: true, factory: factory, ice: []),
              let b = Link(peer: "", id: "b", isMedia: true, factory: factory, ice: []) else { return }
        b.muteRemote = true
        a.onCandidate = { [weak b] in b?.add($0) }
        b.onCandidate = { [weak a] in a?.add($0) }
        a.pc.add(mic, streamIds: ["loop"])
        loop = [a, b]
        a.pc.offer(for: noConstraints) { offer, _ in
            guard let offer else { return }
            a.pc.setLocalDescription(offer) { _ in
                b.pc.setRemoteDescription(offer) { _ in
                    DispatchQueue.main.async { b.remoteIsSet() }
                    b.pc.answer(for: noConstraints) { answer, _ in
                        guard let answer else { return }
                        b.pc.setLocalDescription(answer) { _ in
                            a.pc.setRemoteDescription(answer) { _ in DispatchQueue.main.async { a.remoteIsSet() } }
                        }
                    }
                }
            }
        }
    }

    private func measure() {
        guard let pc = loop.first?.pc else { return }
        pc.statistics { [weak self] report in
            var e = 0.0, d = 0.0
            for s in report.statistics.values where s.type == "media-source" {
                e = (s.values["totalAudioEnergy"] as? NSNumber)?.doubleValue ?? 0
                d = (s.values["totalSamplesDuration"] as? NSNumber)?.doubleValue ?? 0
            }
            DispatchQueue.main.async { self?.heard(e, d) }
        }
    }

    private func heard(_ e: Double, _ d: Double) {
        guard running else { return }
        let de = e - energy, dd = d - duration
        energy = e; duration = d
        if dd <= 0 || de < 0 {
            if Date().timeIntervalSince(micSeen) > 12 { revive() }
            return
        }
        micSeen = Date()
        let db = 10 * log10(de / dd + 1e-12)
        level = max(0, min(1, (db + 70) / 70))
        if db > -15 - sensitivity * 5, Date().timeIntervalSince(lastAlert) > 20 {
            lastAlert = Date()
            alert("Gros bruit ou aboiement détecté")
        }
    }

    /// Relance le micro après un appel, Siri ou une coupure.
    private func revive() {
        micSeen = Date(); energy = 0; duration = 0
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        try? openAudio()
        openLoop()
    }

    private func alert(_ text: String) {
        note(text)
        links.values.forEach { $0.send(["t": "alert", "text": text]) }
        guard push, let u = URL(string: "https://ntfy.sh/" + topic) else { return }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"; r.httpBody = Data(text.utf8)
        r.setValue("ChienCam", forHTTPHeaderField: "Title")
        URLSession.shared.dataTask(with: r).resume()
    }

    // MARK: appels du Viewer

    private func receive(_ j: [String: Any]) {
        guard let src = j["src"] as? String, let p = j["payload"] as? [String: Any], let id = p["connectionId"] as? String else { return }
        switch j["type"] as? String {
        case "OFFER":
            guard let sdp = (p["sdp"] as? [String: Any])?["sdp"] as? String else { return }
            answer(src, id, media: p["type"] as? String == "media", sdp: sdp)
        case "CANDIDATE":
            guard let c = p["candidate"] as? [String: Any], let s = c["candidate"] as? String else { return }
            let line = (c["sdpMLineIndex"] as? NSNumber)?.int32Value ?? 0
            links[id]?.add(RTCIceCandidate(sdp: s, sdpMLineIndex: line, sdpMid: c["sdpMid"] as? String))
        default: break
        }
    }

    private func answer(_ src: String, _ id: String, media: Bool, sdp: String) {
        drop { media ? $0.isMedia : ($0.id == id) } // un seul Viewer à la fois
        guard let link = Link(peer: src, id: id, isMedia: media, factory: factory, ice: ice) else { return }
        links[id] = link
        let kind = media ? "media" : "data"
        link.onCandidate = { [weak self] c in
            guard !c.sdp.contains(" 127.0.0.1 "), !c.sdp.contains(" ::1 ") else { return }
            self?.signal?.send(["type": "CANDIDATE", "dst": src, "payload": ["type": kind, "connectionId": id,
                "candidate": ["candidate": c.sdp, "sdpMid": c.sdpMid ?? "0", "sdpMLineIndex": Int(c.sdpMLineIndex)] as [String: Any]] as [String: Any]])
        }
        if media {
            link.onIce = { [weak self, weak link] st in if let link { self?.ice(link, st) } }
            if let mic { link.pc.add(mic, streamIds: ["chien"]) }
            if let video, AVCaptureDevice.authorizationStatus(for: .video) == .authorized { link.pc.add(video, streamIds: ["chien"]) }
        } else {
            link.onIce = { [weak self, weak link] st in
                if let link, st == .failed || st == .closed { self?.drop { $0 === link } }
            }
            link.onChannelOpen = { [weak link] in
                let locked = UIApplication.shared.applicationState == .background
                link?.send(["t": "ack", "m": locked ? "iPhone verrouillé : son seul" : "Liaison prête"])
            }
            link.onData = { [weak self, weak link] d in self?.command(d, link) }
        }
        link.pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { [weak self] err in
            guard err == nil else { return }
            DispatchQueue.main.async { link.remoteIsSet() }
            link.pc.answer(for: noConstraints) { ans, _ in
                guard let ans else { return }
                link.pc.setLocalDescription(ans) { _ in
                    DispatchQueue.main.async {
                        self?.signal?.send(["type": "ANSWER", "dst": src, "payload": ["type": kind, "connectionId": id,
                            "sdp": ["type": "answer", "sdp": ans.sdp]] as [String: Any]])
                    }
                }
            }
        }
    }

    private func ice(_ link: Link, _ st: RTCIceConnectionState) {
        switch st {
        case .connected, .completed:
            guard !listening else { return }
            listening = true; refresh(); note("Un Viewer s'est connecté"); tellPhone(); startCamera()
        case .failed, .closed: drop { $0 === link }
        case .disconnected:
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak link] in
                guard let self, let link, link.pc.iceConnectionState == .disconnected else { return }
                self.drop { $0 === link }
            }
        default: break
        }
    }

    private func drop(_ which: (Link) -> Bool) {
        for l in links.values.filter(which) { l.close(); links[l.id] = nil }
        if listening, !links.values.contains(where: { $0.isMedia }) {
            listening = false; refresh(); note("Le Viewer est parti"); stopCamera()
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["live"])
        }
    }

    /// L'iPhone de la maison affiche toujours clairement quand quelqu'un écoute.
    private func tellPhone() {
        let c = UNMutableNotificationContent()
        c.title = "ChienCam"; c.body = "Quelqu'un écoute ce téléphone en direct."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "live", content: c, trigger: nil))
    }

    private func command(_ d: [String: Any], _ link: Link?) {
        switch d["t"] as? String {
        case "beep": beep(); link?.send(["t": "ack", "m": "Bip joué à la maison"])
        case "cam":
            if UIApplication.shared.applicationState == .background {
                link?.send(["t": "ack", "m": "Caméra impossible : l'iPhone est verrouillé"])
            } else { flip() }
        default: break
        }
    }

    private func beep() {
        let rate = 22_050, n = rate * 16 / 10
        var pcm = Data(capacity: n * 2)
        for i in 0..<n {
            let t = Double(i) / Double(rate), on = t.truncatingRemainder(dividingBy: 0.4) < 0.3
            let v = Int16(on ? sin(2 * .pi * 700 * t) * 16_000 : 0)
            withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var w = Data()
        func u32(_ x: Int) { withUnsafeBytes(of: UInt32(x).littleEndian) { w.append(contentsOf: $0) } }
        func u16(_ x: Int) { withUnsafeBytes(of: UInt16(x).littleEndian) { w.append(contentsOf: $0) } }
        w.append(Data("RIFF".utf8)); u32(36 + pcm.count); w.append(Data("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        w.append(Data("data".utf8)); u32(pcm.count); w.append(pcm)
        player = try? AVAudioPlayer(data: w)
        player?.play()
    }

    // MARK: caméra (iOS la coupe dès que l'écran est verrouillé)

    func flip() { front.toggle(); cameraOn = false; startCamera() }

    private func startCamera() {
        guard listening, !cameraOn, let camera, UIApplication.shared.applicationState != .background,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        let all = RTCCameraVideoCapturer.captureDevices()
        guard let dev = all.first(where: { $0.position == (front ? .front : .back) }) ?? all.first,
              let fmt = RTCCameraVideoCapturer.supportedFormats(for: dev).min(by: { gap($0) < gap($1) }) else { return }
        cameraOn = true
        camera.startCapture(with: dev, format: fmt, fps: 15)
    }
    private func stopCamera() { if cameraOn { camera?.stopCapture() }; cameraOn = false }
    private func gap(_ f: AVCaptureDevice.Format) -> Int {
        let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        return abs(Int(d.width) - 640) + abs(Int(d.height) - 480)
    }

    private func observe() {
        let n = NotificationCenter.default
        observers.append(n.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.stopCamera() })
        observers.append(n.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.startCamera() })
        observers.append(n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] m in
            let raw = m.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 1
            if AVAudioSession.InterruptionType(rawValue: raw) == .ended { self?.revive() }
        })
        observers.append(n.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in self?.revive() })
    }
}
