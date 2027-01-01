import Foundation
import WebRTC

let noConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)

/// Une liaison WebRTC. Les évènements reviennent toujours sur le fil principal.
final class Link: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    let peer: String, id: String, isMedia: Bool
    var pc: RTCPeerConnection!
    var channel: RTCDataChannel?
    var onCandidate: (RTCIceCandidate) -> Void = { _ in }
    var onIce: (RTCIceConnectionState) -> Void = { _ in }
    var onChannelOpen: () -> Void = {}
    var onData: ([String: Any]) -> Void = { _ in }
    var muteRemote = false
    private var remoteReady = false
    private var waiting: [RTCIceCandidate] = []

    init?(peer: String, id: String, isMedia: Bool, factory: RTCPeerConnectionFactory, ice: [RTCIceServer]) {
        self.peer = peer; self.id = id; self.isMedia = isMedia
        super.init()
        let c = RTCConfiguration()
        c.iceServers = ice
        c.sdpSemantics = .unifiedPlan
        c.continualGatheringPolicy = .gatherContinually
        guard let p = factory.peerConnection(with: c, constraints: noConstraints, delegate: self) else { return nil }
        pc = p
    }

    func remoteIsSet() {
        remoteReady = true
        waiting.forEach { pc.add($0) { _ in } }
        waiting = []
    }
    func add(_ c: RTCIceCandidate) { if remoteReady { pc.add(c) { _ in } } else { waiting.append(c) } }
    func close() { onIce = { _ in }; onData = { _ in }; onChannelOpen = {}; onCandidate = { _ in }; channel?.close(); pc.close() }

    func send(_ o: [String: Any]) {
        guard let ch = channel, ch.readyState == .open, let d = try? JSONSerialization.data(withJSONObject: o) else { return }
        ch.sendData(RTCDataBuffer(data: d, isBinary: true))
    }

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        if muteRemote { stream.audioTracks.forEach { $0.isEnabled = false } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async { self.onIce(newState) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async { self.onCandidate(candidate) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        DispatchQueue.main.async {
            self.channel = dataChannel
            dataChannel.delegate = self
            if dataChannel.readyState == .open { self.onChannelOpen() }
        }
    }
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        DispatchQueue.main.async { if dataChannel.readyState == .open { self.onChannelOpen() } }
    }
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let j = (try? JSONSerialization.jsonObject(with: buffer.data)) as? [String: Any] else { return }
        DispatchQueue.main.async { self.onData(j) }
    }
}
