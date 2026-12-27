import Foundation
import MultipeerConnectivity

public struct PeerPlaybackEnvelope: Codable {
    public enum Kind: String, Codable {
        case stateUpdate
        case handoffClaim
        case clearSession
    }

    public let kind: Kind
    public let session: APIPlaybackSessionData?
    public let senderDeviceId: String
    public let sentAt: Date
}

/// Encrypted local Wi-Fi / Bluetooth peer-to-peer playback transport (`MultipeerConnectivity`).
/// Delivers ~50–100ms Spotify-like live presence and instant "Listen Here" auto-pause between
/// your iPhone, iPad, and Mac on the same network, gated by an iCloud Keychain shared secret.
public final class LocalPeerPlaybackTransport: NSObject {
    public static let serviceType = "polar-sync"

    public var onEnvelopeReceived: ((PeerPlaybackEnvelope) -> Void)?
    public var onConnectedPeersChanged: (([String]) -> Void)?

    private let myPeerID: MCPeerID
    private let groupSecret: String
    private let groupFingerprint: String
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var isRunning = false

    public override init() {
        let displayName = "\(APIClient.shared.deviceName) (\(APIClient.shared.deviceId.suffix(4)))"
        self.myPeerID = MCPeerID(displayName: String(displayName.prefix(60)))
        self.groupSecret = KeychainPeerSecret.getOrCreateSecret()
        self.groupFingerprint = KeychainPeerSecret.shortFingerprint(for: groupSecret)
        super.init()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        let mcSession = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        mcSession.delegate = self
        self.session = mcSession

        let adv = MCNearbyServiceAdvertiser(
            peer: myPeerID,
            discoveryInfo: ["g": groupFingerprint],
            serviceType: Self.serviceType
        )
        adv.delegate = self
        adv.startAdvertisingPeer()
        self.advertiser = adv

        let br = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        self.browser = br
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        session?.disconnect()
        session = nil
        DispatchQueue.main.async { [weak self] in
            self?.onConnectedPeersChanged?([])
        }
    }

    public func broadcast(_ envelope: PeerPlaybackEnvelope) {
        guard let session, !session.connectedPeers.isEmpty else { return }
        guard let data = try? encoder.encode(envelope) else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }

    public var connectedPeerNames: [String] {
        session?.connectedPeers.map(\.displayName) ?? []
    }
}

extension LocalPeerPlaybackTransport: MCNearbyServiceAdvertiserDelegate {
    public func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        // Only accept invitations carrying the matching iCloud Keychain secret
        guard let context,
              let incomingSecret = String(data: context, encoding: .utf8),
              incomingSecret == groupSecret,
              let session else {
            invitationHandler(false, nil)
            return
        }
        invitationHandler(true, session)
    }

    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        // Local network permission declined or unavailable; CloudKit fallback stays active
    }
}

extension LocalPeerPlaybackTransport: MCNearbyServiceBrowserDelegate {
    public func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        guard let session,
              info?["g"] == groupFingerprint,
              !session.connectedPeers.contains(peerID) else {
            return
        }
        // Deterministic tie-breaker so only one peer sends the invite
        if myPeerID.displayName < peerID.displayName {
            browser.invitePeer(peerID, to: session, withContext: Data(groupSecret.utf8), timeout: 10)
        }
    }

    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        // Graceful fallback to CloudKit-only sync
    }
}

extension LocalPeerPlaybackTransport: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let names = session.connectedPeers.map(\.displayName)
        DispatchQueue.main.async { [weak self] in
            self?.onConnectedPeersChanged?(names)
        }
    }

    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let envelope = try? decoder.decode(PeerPlaybackEnvelope.self, from: data) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onEnvelopeReceived?(envelope)
        }
    }

    public func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    public func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    public func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
