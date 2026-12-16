//
//  VolumeHUDDiagnosticTests.swift
//  StrixTests
//
//  一時的な調査用。MPVolumeView の出し入れで標準音量 HUD の有効/無効がどう切り替わるかを記録する
//

import Testing
import UIKit
import MediaPlayer
import ObjectiveC

@MainActor
private enum HUDRecorder {
    static var calls: [String] = []
    static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        hook(UIWindowScene.self, "_setSystemVolumeHUDEnabled:forAudioCategory:", label: "scene")
        hook(UIApplication.self, "setSystemVolumeHUDEnabled:forAudioCategory:", label: "app")
    }

    private static func hook(_ cls: AnyClass, _ name: String, label: String) {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(cls, sel) else {
            calls.append("\(label): no method")
            return
        }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        let block: @convention(block) (AnyObject, Bool, AnyObject?) -> Void = { obj, enabled, category in
            let text = "\(label) \(enabled ? "ENABLE" : "DISABLE") \(String(describing: category))"
            MainActor.assumeIsolated { calls.append(text) }
            original(obj, sel, enabled, category)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    static func mark(_ step: String) {
        calls.append("---- \(step)")
    }
}

@MainActor
struct VolumeHUDDiagnosticTests {

    private func window() async -> UIWindow? {
        for _ in 0..<50 {
            if let w = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first {
                return w
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(800))
    }

    private func makeView() -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
        view.alpha = 0.0001
        view.isUserInteractionEnabled = false
        return view
    }

    @Test func recordHUDToggles() async {
        HUDRecorder.install()
        guard let window = await window() else {
            Issue.record("no window")
            return
        }
        await settle()
        HUDRecorder.mark("baseline")

        // 1. 置いて外すだけ
        let a = makeView()
        window.addSubview(a)
        await settle()
        HUDRecorder.mark("A added")
        a.removeFromSuperview()
        await settle()
        HUDRecorder.mark("A removed")

        // 2. 隠してから外す
        let b = makeView()
        window.addSubview(b)
        await settle()
        HUDRecorder.mark("B added")
        b.isHidden = true
        await settle()
        HUDRecorder.mark("B hidden")
        b.removeFromSuperview()
        await settle()
        HUDRecorder.mark("B removed")

        // 3. 透明度 0 にしてから外す
        let c = makeView()
        window.addSubview(c)
        await settle()
        HUDRecorder.mark("C added")
        c.alpha = 0
        await settle()
        HUDRecorder.mark("C alpha0")
        c.removeFromSuperview()
        await settle()
        HUDRecorder.mark("C removed")

        // 4. 置いたまま isHidden で出し入れする
        let d = makeView()
        d.isHidden = true
        window.addSubview(d)
        await settle()
        HUDRecorder.mark("D added hidden")
        d.isHidden = false
        await settle()
        HUDRecorder.mark("D shown")
        d.isHidden = true
        await settle()
        HUDRecorder.mark("D hidden again")
        d.removeFromSuperview()
        await settle()
        HUDRecorder.mark("D removed")

        let report = HUDRecorder.calls.joined(separator: "\n")
        print("HUDDIAG-BEGIN\n\(report)\nHUDDIAG-END")
        Issue.record(Comment(rawValue: "HUDDIAG\n" + report))
    }
}
