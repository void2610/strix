//
//  RichTextView.swift
//  Strix
//

import SwiftUI
import UIKit
import Nuke

/// リンクとカスタム絵文字（画像）を含むテキスト。
/// 描画と押下判定は同じ NSTextLayoutManager（UITextView）で行う。
/// リンク以外を押したときは onTap を呼ぶ（開閉など、置く側の操作）。
struct RichTextView: View {
    let content: RichTextContent
    var textStyle: UIFont.TextStyle = .subheadline
    var textColor: UIColor = .label
    var lineLimit: Int?
    var onOpen: (RichTextContent.Destination) -> Void = { _ in }
    var onTap: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var images: [URL: UIImage] = [:]
    @State private var failedURLs: Set<URL> = []

    var body: some View {
        RichTextTextView(content: content, textStyle: textStyle, textColor: textColor,
                         lineLimit: lineLimit, images: images,
                         onOpen: onOpen, onTap: onTap)
            .id(dynamicTypeSize)
            .task(id: content) { await loadImages() }
    }

    private func loadImages() async {
        for attachment in content.attachments
            where images[attachment.imageURL] == nil && !failedURLs.contains(attachment.imageURL) {
            do {
                images[attachment.imageURL] = try await ImagePipeline.shared.image(for: attachment.imageURL)
            } catch {
                // 失敗時は代わりの文字（例: :_thinkKansya:）を出し続ける
                if !Task.isCancelled { failedURLs.insert(attachment.imageURL) }
            }
        }
    }
}

private struct RichTextTextView: UIViewRepresentable {
    let content: RichTextContent
    let textStyle: UIFont.TextStyle
    let textColor: UIColor
    let lineLimit: Int?
    let images: [URL: UIImage]
    let onOpen: (RichTextContent.Destination) -> Void
    let onTap: (() -> Void)?

    func makeUIView(context: Context) -> RichTextUITextView {
        let storage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        storage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byTruncatingTail
        layoutManager.textContainer = container

        let textView = RichTextUITextView(frame: .zero, textContainer: container)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.dataDetectorTypes = []
        textView.adjustsFontForContentSizeCategory = true
        textView.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)
        return textView
    }

    func updateUIView(_ textView: RichTextUITextView, context: Context) {
        context.coordinator.onOpen = onOpen
        context.coordinator.onTap = onTap
        context.coordinator.destinations = content.links.map(\.destination)
        textView.textContainer.maximumNumberOfLines = lineLimit ?? 0
        textView.linkTextAttributes = [.foregroundColor: textView.tintColor as Any]
        textView.attributedText = Self.makeAttributedString(content: content, textStyle: textStyle,
                                                            textColor: textColor,
                                                            linkColor: textView.tintColor,
                                                            images: images)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView textView: RichTextUITextView,
                      context: Context) -> CGSize? {
        let width = proposal.width ?? UIView.layoutFittingExpandedSize.width
        return textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var onOpen: (RichTextContent.Destination) -> Void = { _ in }
        var onTap: (() -> Void)?
        var destinations: [RichTextContent.Destination] = []

        func textView(_ textView: UITextView, shouldInteractWith URL: URL,
                      in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
            if URL.scheme == "strix-rich", let index = Int(URL.host ?? ""),
               destinations.indices.contains(index) {
                onOpen(destinations[index])
            }
            return false
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                      defaultAction: UIAction) -> UIAction? {
            if case .link(let url) = textItem.content, url.scheme == "strix-rich",
               let index = Int(url.host ?? ""), destinations.indices.contains(index) {
                let destination = destinations[index]
                return UIAction { [weak self] _ in self?.onOpen(destination) }
            }
            return nil
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let textView = recognizer.view as? UITextView else { return }
            // リンクの押下は delegate が受けるので、ここでは開閉だけを扱う
            if !Self.isLink(at: recognizer.location(in: textView), in: textView) {
                onTap?()
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        /// 描画と同じ NSTextLayoutManager で、押した場所がリンクかどうかを返す
        private static func isLink(at point: CGPoint, in textView: UITextView) -> Bool {
            guard let layoutManager = textView.textLayoutManager,
                  let storage = layoutManager.textContentManager as? NSTextContentStorage,
                  textView.attributedText.length > 0 else { return false }
            let location = CGPoint(x: point.x - textView.textContainerInset.left,
                                   y: point.y - textView.textContainerInset.top)
            layoutManager.ensureLayout(for: layoutManager.documentRange)
            guard let fragment = layoutManager.textLayoutFragment(for: location) else { return false }
            for line in fragment.textLineFragments {
                let lineRect = line.typographicBounds.offsetBy(dx: fragment.layoutFragmentFrame.origin.x,
                                                               dy: fragment.layoutFragmentFrame.origin.y)
                guard lineRect.insetBy(dx: -2, dy: -2).contains(location) else { continue }
                let elementStart = storage.offset(from: layoutManager.documentRange.location,
                                                  to: fragment.rangeInElement.location)
                let start = elementStart + line.characterRange.location
                let end = start + line.characterRange.length
                guard start < end else { return false }
                var index = start
                for candidate in start..<end {
                    let x = line.locationForCharacter(at: candidate - start).x
                        + fragment.layoutFragmentFrame.origin.x
                    if x <= location.x { index = candidate }
                }
                return textView.attributedText.attribute(RichTextTextView.destinationKey,
                                                         at: index, effectiveRange: nil) != nil
            }
            return false
        }
    }

    static let destinationKey = NSAttributedString.Key("strix.richTextDestination")

    /// 本文へリンクと絵文字の画像を付けた文字列を作る。
    /// 画像がまだ無い絵文字は、代わりの文字のまま出す。
    static func makeAttributedString(content: RichTextContent, textStyle: UIFont.TextStyle,
                                     textColor: UIColor, linkColor: UIColor,
                                     images: [URL: UIImage]) -> NSAttributedString {
        let font = UIFont.preferredFont(forTextStyle: textStyle)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.minimumLineHeight = font.lineHeight
        let result = NSMutableAttributedString()
        let nsText = content.text as NSString
        var cursor = 0

        func appendText(from start: Int, to end: Int) {
            guard end > start else { return }
            var position = start
            while position < end {
                let linkIndex = content.links.firstIndex {
                    position >= $0.range.location && position < $0.range.location + $0.range.length
                }
                let link = linkIndex.map { content.links[$0] }
                let nextBoundary = link.map { min(end, $0.range.location + $0.range.length) }
                    ?? content.links.filter { $0.range.location > position }
                    .map(\.range.location).min().map { min(end, $0) } ?? end
                let segment = NSMutableAttributedString(
                    string: nsText.substring(with: NSRange(location: position,
                                                           length: nextBoundary - position)),
                    attributes: [.font: font, .foregroundColor: textColor,
                                 .paragraphStyle: paragraphStyle])
                if let linkIndex {
                    segment.addAttributes([.foregroundColor: linkColor,
                                           .link: URL(string: "strix-rich://\(linkIndex)")!,
                                           destinationKey: linkIndex],
                                          range: NSRange(location: 0, length: segment.length))
                }
                result.append(segment)
                position = nextBoundary
            }
        }

        for attachment in content.attachments {
            let start = attachment.range.location
            guard start >= cursor else { continue }
            appendText(from: cursor, to: start)
            let linkIndex = content.links.firstIndex {
                start >= $0.range.location && start < $0.range.location + $0.range.length
            }
            if let image = images[attachment.imageURL] {
                let textAttachment = NSTextAttachment()
                textAttachment.image = image
                textAttachment.accessibilityLabel = attachment.label
                // 行の高さが跳ねないよう、文字の高さに収める
                let layoutHeight = attachment.layoutHeight ?? 16
                let layoutWidth = attachment.layoutWidth ?? layoutHeight
                let height = min(layoutHeight * font.pointSize / 14, font.lineHeight)
                let width = layoutHeight > 0 ? height * layoutWidth / layoutHeight : height
                textAttachment.bounds = CGRect(x: 0, y: (font.capHeight - height) / 2,
                                               width: width, height: height)
                let segment = NSMutableAttributedString(attachment: textAttachment)
                segment.addAttributes([.font: font, .paragraphStyle: paragraphStyle],
                                      range: NSRange(location: 0, length: segment.length))
                if let linkIndex {
                    segment.addAttributes([.link: URL(string: "strix-rich://\(linkIndex)")!,
                                           destinationKey: linkIndex],
                                          range: NSRange(location: 0, length: segment.length))
                }
                result.append(segment)
            } else if attachment.range.length > 0 {
                appendText(from: start, to: start + attachment.range.length)
            }
            cursor = start + attachment.range.length
        }
        appendText(from: cursor, to: nsText.length)
        return result
    }
}

/// 絵文字の画像にも読み上げ要素を付ける（UITextView は添付画像を要素にしないため）
final class RichTextUITextView: UITextView {
    override var accessibilityElements: [Any]? {
        get {
            var elements = super.accessibilityElements ?? []
            elements.append(contentsOf: emojiAccessibilityElements())
            return elements
        }
        set { super.accessibilityElements = newValue }
    }

    private func emojiAccessibilityElements() -> [UIAccessibilityElement] {
        guard let layoutManager = textLayoutManager,
              let storage = layoutManager.textContentManager as? NSTextContentStorage,
              attributedText.length > 0 else { return [] }
        layoutManager.ensureLayout(for: layoutManager.documentRange)
        var result: [UIAccessibilityElement] = []
        attributedText.enumerateAttribute(.attachment,
                                          in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  let label = attachment.accessibilityLabel,
                  let location = storage.location(layoutManager.documentRange.location,
                                                  offsetBy: range.location),
                  let fragment = layoutManager.textLayoutFragment(for: location) else { return }
            for line in fragment.textLineFragments {
                let elementStart = storage.offset(from: layoutManager.documentRange.location,
                                                  to: fragment.rangeInElement.location)
                let lineStart = elementStart + line.characterRange.location
                let lineEnd = lineStart + line.characterRange.length
                guard range.location >= lineStart, range.location < lineEnd else { continue }
                let x = line.locationForCharacter(at: range.location - lineStart).x
                    + fragment.layoutFragmentFrame.origin.x
                let y = fragment.layoutFragmentFrame.origin.y + line.typographicBounds.origin.y
                let rect = CGRect(x: x, y: y,
                                  width: max(attachment.bounds.width, 1),
                                  height: line.typographicBounds.height)
                let element = UIAccessibilityElement(accessibilityContainer: self)
                element.accessibilityLabel = label
                element.accessibilityTraits = .image
                element.accessibilityFrame = convert(rect, to: nil)
                result.append(element)
            }
        }
        return result
    }
}
