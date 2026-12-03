//
//  SSHPostQuantumKeyExchange.swift
//  Pareto Security
//
//  Created by Janez Troha on 03/12/2026.
//

import Foundation

class SSHPostQuantumKeyExchangeCheck: SSHConfigCheck {
    static let sharedInstance = SSHPostQuantumKeyExchangeCheck()

    /// Hybrid post-quantum key exchange families OpenSSH ships: ML-KEM (10.0+) and sntrup761 (9.0+).
    static let postQuantumFamilies = ["mlkem", "sntrup761"]

    override var UUID: String {
        "d71104d6-3508-48b5-aae1-4b60e37ffde2"
    }

    override var TitleON: String {
        "SSH prefers post-quantum key exchange"
    }

    override var TitleOFF: String {
        "SSH prefers classical key exchange"
    }

    /// SSH picks the first algorithm in the client's list that the server also supports, so a classical
    /// algorithm ahead of a post-quantum one wins against nearly every server. Each family the client
    /// offers has to come before the first classical algorithm: servers running OpenSSH 9.0 to 9.8
    /// only know sntrup761, so ML-KEM alone at the front still falls back to a classical exchange.
    override class func passes(settings: [String: String]) -> Bool? {
        guard let value = settings["kexalgorithms"] else {
            return nil
        }
        let algorithms = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let family = { (algorithm: String) in postQuantumFamilies.first { algorithm.hasPrefix($0) } }
        let firstClassical = algorithms.firstIndex { family($0) == nil } ?? algorithms.count
        let offered = Set(algorithms.compactMap(family))
        let preferred = Set(algorithms[..<firstClassical].compactMap(family))
        return !offered.isEmpty && offered == preferred
    }
}
