//
//  OriginalAudioTrack.swift
//  Strix
//
//  多言語音声の中で「元の音声（original）」を見分ける判定を一元化する。
//  HLS の #EXT-X-MEDIA と adaptiveFormats の audioTrack の両方から使う。
//

import Foundation

/// 元の音声の印。実データでは次の形で現れる。
/// - HLS: NAME="日本語 - original" / "American English - dubbed-auto" / "日本語 - dubbed"、
///   YT-EXT-XTAGS と YT-EXT-AUDIO-CONTENT-ID="ja.4"（吹き替えは ".3"、自動吹き替えは ".10"）、
///   DEFAULT は元の音声も含めて全て NO
/// - adaptiveFormats: audioTrack.displayName="日本語（オリジナル）"、id="ja.4"、xtags
///   （audioIsDefault はクライアントの hl に寄ることがあるため、印が無いときの次点に留める）
enum OriginalAudioTrack {

    /// 選択時の優先順位（大きいほど優先）。
    /// 元の音声の印 > 印なしで既定 > 印なし > 吹き替えの印ありで既定 > 吹き替えの印あり。
    static func rank(
        xtags: String?,
        name: String?,
        audioContentId: String?,
        isDefault: Bool
    ) -> Int {
        switch mark(xtags: xtags, name: name, audioContentId: audioContentId) {
        case .original:
            return 4
        case .unknown:
            return isDefault ? 3 : 2
        case .dubbed:
            return isDefault ? 1 : 0
        }
    }

    /// 元の音声か吹き替えかの印が付いているか（吹き替えの無い動画では付かない）。
    static func hasMark(xtags: String?, name: String?, audioContentId: String?) -> Bool {
        mark(xtags: xtags, name: name, audioContentId: audioContentId) != .unknown
    }

    /// 元の音声の印が付いているか。
    static func isOriginal(xtags: String?, name: String?, audioContentId: String?) -> Bool {
        mark(xtags: xtags, name: name, audioContentId: audioContentId) == .original
    }

    /// 吹き替えの印が付いているか。
    static func isDubbed(xtags: String?, name: String?, audioContentId: String?) -> Bool {
        mark(xtags: xtags, name: name, audioContentId: audioContentId) == .dubbed
    }

    private enum Mark {
        case original
        case dubbed
        case unknown
    }

    private static func mark(xtags: String?, name: String?, audioContentId: String?) -> Mark {
        if let content = audioContent(fromXtags: xtags) {
            return content
        }
        if let name {
            let lower = name.lowercased()
            if lower.hasSuffix("- original") || lower.contains("(original)")
                || name.contains("（オリジナル）") || lower.contains(" original drc") {
                return .original
            }
            if lower.hasSuffix("- dubbed") || lower.hasSuffix("- dubbed-auto")
                || lower.contains("- dubbed ") {
                return .dubbed
            }
        }
        if let audioContentId {
            if audioContentId.hasSuffix(".4") {
                return .original
            }
            if audioContentId.hasSuffix(".3") || audioContentId.hasSuffix(".10") {
                return .dubbed
            }
        }
        return .unknown
    }

    /// xtags から acont（original / dubbed / dubbed-auto）を取り出す。
    /// adaptiveFormats と YT-EXT-XTAGS では base64 化された protobuf 風の値で、
    /// 中に "acont" と値の文字列がそのまま入る。平文 "acont=original:lang=ja" の形も受ける。
    private static func audioContent(fromXtags xtags: String?) -> Mark? {
        guard let xtags, !xtags.isEmpty else { return nil }
        let candidates = [xtags, decodedXtags(xtags)].compactMap { $0 }
        for candidate in candidates {
            let lower = candidate.lowercased()
            guard lower.contains("acont") else { continue }
            if lower.contains("original") {
                return .original
            }
            if lower.contains("dubbed") {
                return .dubbed
            }
        }
        return nil
    }

    private static func decodedXtags(_ xtags: String) -> String? {
        var base64 = xtags
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
