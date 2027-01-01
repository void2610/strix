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
    /// 全文がこの行数を超えるかを onTruncatedChange で知らせる（表示の行数制限とは別）
    var truncationLimit: Int?
    var onOpen: (RichTextContent.Destination) -> Void = { _ in }
    var onTap: (() -> Void)?
    var onTruncatedChange: ((Bool) -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var images: [URL: UIImage] = [:]
    @State private var attemptedPixelHeights: [URL: Int] = [:]

    private struct LoadTaskID: Hashable {
        let content: RichTextContent
        let textStyle: UIFont.TextStyle
        let dynamicTypeSize: DynamicTypeSize
        let displayScale: CGFloat
    }

    var body: some View {
        RichTextTextView(content: content, textStyle: textStyle, textColor: textColor,
                         lineLimit: lineLimit, truncationLimit: truncationLimit,
                         images: images, dynamicTypeSize: dynamicTypeSize,
                         colorScheme: colorScheme,
                         onOpen: onOpen, onTap: onTap,
                         onTruncatedChange: onTruncatedChange)
            .task(id: LoadTaskID(content: content, textStyle: textStyle,
                                 dynamicTypeSize: dynamicTypeSize,
                                 displayScale: displayScale)) {
                await loadImages()
            }
    }

    private func loadImages() async {
        let font = UIFont.preferredFont(forTextStyle: textStyle)
        var targets: [URL: CGSize] = [:]
        for attachment in content.attachments {
            let displaySize = Self.displaySize(for: attachment, font: font)
            let target = CGSize(width: ceil(displaySize.width * displayScale),
                                height: ceil(displaySize.height * displayScale))
            if let existing = targets[attachment.imageURL] {
                targets[attachment.imageURL] = CGSize(width: max(existing.width, target.width),
                                                      height: max(existing.height, target.height))
            } else {
                targets[attachment.imageURL] = target
            }
        }
        let needed = targets.filter { url, target in
            let loadedHeight = images[url].map { $0.size.height * $0.scale } ?? 0
            return loadedHeight < target.height
                && (attemptedPixelHeights[url] ?? 0) < Int(target.height)
        }
        guard !needed.isEmpty else { return }

        // 全部そろってから一度に入れ替え、行の組み直しを繰り返さない
        let loaded = await withTaskGroup(of: (URL, Int, UIImage?).self) { group in
            for (url, target) in needed {
                group.addTask {
                    let upscaled = Self.upscaledImageURL(url, targetPixelSize: target)
                    if upscaled != url,
                       let image = try? await ImagePipeline.shared.image(for: upscaled) {
                        return (url, Int(target.height), image)
                    }
                    let image = try? await ImagePipeline.shared.image(for: url)
                    return (url, Int(target.height), image)
                }
            }
            var results: [(URL, Int, UIImage?)] = []
            for await result in group { results.append(result) }
            return results
        }
        guard !Task.isCancelled else { return }
        for (url, targetHeight, image) in loaded {
            attemptedPixelHeights[url] = max(attemptedPixelHeights[url] ?? 0, targetHeight)
            // 失敗時は代わりの文字（例: :_thinkKansya:）を出し続ける
            if let image { images[url] = image }
        }
    }

    /// 絵文字の表示の大きさ（pt）。行の高さが跳ねないよう文字の高さに収める
    static func displaySize(for attachment: RichTextContent.Attachment,
                            font: UIFont) -> CGSize {
        let layoutHeight = attachment.layoutHeight ?? 16
        let layoutWidth = attachment.layoutWidth ?? layoutHeight
        let height = min(layoutHeight * font.pointSize / 14, font.lineHeight)
        let width = layoutHeight > 0 ? height * layoutWidth / layoutHeight : height
        return CGSize(width: width, height: height)
    }

    /// Google の画像 URL の大きさ指定（=s16-w24-h24 など）を表示に必要な画素数以上へ替える。
    /// 形が違う URL はそのまま返す。
    static func upscaledImageURL(_ url: URL, targetPixelSize: CGSize) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        let path = components.path
        guard let equals = path.lastIndex(of: "="),
              !path[path.index(after: equals)...].contains("/") else { return url }
        let suffix = String(path[path.index(after: equals)...])
        var changed = false
        let tokens = suffix.split(separator: "-", omittingEmptySubsequences: false).map { token -> String in
            guard let kind = token.first, "swh".contains(kind),
                  let value = Int(token.dropFirst()), value > 0 else { return String(token) }
            let target: Int
            switch kind {
            case "s": target = Int(max(targetPixelSize.width, targetPixelSize.height))
            case "w": target = Int(targetPixelSize.width)
            default: target = Int(targetPixelSize.height)
            }
            changed = true
            return "\(kind)\(max(value, target))"
        }
        guard changed else { return url }
        components.path = String(path[...equals]) + tokens.joined(separator: "-")
        return components.url ?? url
    }

    /// 本体と同じ属性付き文字列を1回だけ組んで、行数制限を超えるかを返す
    static func exceedsLineLimit(_ attributedText: NSAttributedString,
                                 width: CGFloat, limit: Int) -> Bool {
        guard width > 0, attributedText.length > 0 else { return false }
        let storage = NSTextContentStorage()
        storage.attributedString = attributedText
        let layoutManager = NSTextLayoutManager()
        storage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: width,
                                                     height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        layoutManager.textContainer = container
        var lines = 0
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location,
                                                   options: [.ensuresLayout]) { fragment in
            lines += fragment.textLineFragments.count
            return lines <= limit
        }
        return lines > limit
    }
}

private struct RichTextTextView: UIViewRepresentable {
    let content: RichTextContent
    let textStyle: UIFont.TextStyle
    let textColor: UIColor
    let lineLimit: Int?
    let truncationLimit: Int?
    let images: [URL: UIImage]
    let dynamicTypeSize: DynamicTypeSize
    let colorScheme: ColorScheme
    let onOpen: (RichTextContent.Destination) -> Void
    let onTap: (() -> Void)?
    let onTruncatedChange: ((Bool) -> Void)?

    func makeUIView(context: Context) -> UITextView {
        let storage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        storage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byTruncatingTail
        layoutManager.textContainer = container

        let textView = UITextView(frame: .zero, textContainer: container)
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

    func updateUIView(_ textView: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onOpen = onOpen
        coordinator.onTap = onTap
        coordinator.onTruncatedChange = onTruncatedChange
        coordinator.links = content.links

        let maximumLines = lineLimit ?? 0
        if textView.textContainer.maximumNumberOfLines != maximumLines {
            textView.textContainer.maximumNumberOfLines = maximumLines
            coordinator.cachedSize = nil
        }
        let accessibilityText = content.accessibilityText
        if textView.accessibilityValue != accessibilityText {
            textView.accessibilityValue = accessibilityText
        }

        let font = UIFont.preferredFont(forTextStyle: textStyle)
        let key = Coordinator.RenderKey(content: content, textStyle: textStyle,
                                        fontPointSize: font.pointSize,
                                        textColor: textColor, linkColor: textView.tintColor,
                                        colorScheme: colorScheme,
                                        imageSignature: imageSignature)
        guard coordinator.renderKey != key else {
            coordinator.reportTruncationIfNeeded(width: coordinator.lastWidth,
                                                 limit: truncationLimit)
            return
        }
        let attributedText = Self.makeAttributedString(content: content, font: font,
                                                       textColor: textColor,
                                                       linkColor: textView.tintColor,
                                                       images: images)
        coordinator.renderKey = key
        coordinator.attributedText = attributedText
        coordinator.invalidateCachedLayout()
        textView.linkTextAttributes = [.foregroundColor: textView.tintColor as Any]
        textView.attributedText = attributedText
        coordinator.reportTruncationIfNeeded(width: coordinator.lastWidth,
                                             limit: truncationLimit)
    }

    private var imageSignature: [Coordinator.ImageSignature] {
        content.attachments.compactMap { attachment in
            images[attachment.imageURL].map {
                Coordinator.ImageSignature(url: attachment.imageURL,
                                           width: $0.size.width, height: $0.size.height,
                                           scale: $0.scale)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView textView: UITextView,
                      context: Context) -> CGSize? {
        let coordinator = context.coordinator
        if coordinator.renderKey == nil {
            updateUIView(textView, context: context)
        }
        let width = proposal.width ?? textView.bounds.width
        guard width > 0 else { return nil }
        coordinator.lastWidth = width
        coordinator.reportTruncationIfNeeded(width: width, limit: truncationLimit)

        let sizeKey = Coordinator.SizeKey(renderKey: coordinator.renderKey,
                                          width: width, lineLimit: lineLimit)
        if coordinator.cachedSizeKey == sizeKey, let cachedSize = coordinator.cachedSize {
            return cachedSize
        }
        let size = textView.sizeThatFits(CGSize(width: width,
                                                height: .greatestFiniteMagnitude))
        coordinator.cachedSizeKey = sizeKey
        coordinator.cachedSize = size
        return size
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        struct ImageSignature: Equatable {
            let url: URL
            let width: CGFloat
            let height: CGFloat
            let scale: CGFloat
        }

        struct RenderKey: Equatable {
            let content: RichTextContent
            let textStyle: UIFont.TextStyle
            let fontPointSize: CGFloat
            let textColor: UIColor
            let linkColor: UIColor
            let colorScheme: ColorScheme
            let imageSignature: [ImageSignature]
        }

        struct SizeKey: Equatable {
            let renderKey: RenderKey?
            let width: CGFloat
            let lineLimit: Int?
        }

        private struct TruncationKey: Equatable {
            let renderKey: RenderKey?
            let width: CGFloat
            let limit: Int
        }

        var onOpen: (RichTextContent.Destination) -> Void = { _ in }
        var onTap: (() -> Void)?
        var onTruncatedChange: ((Bool) -> Void)?
        var links: [RichTextContent.Link] = []
        var renderKey: RenderKey?
        var attributedText: NSAttributedString?
        var lastWidth: CGFloat = 0
        var cachedSizeKey: SizeKey?
        var cachedSize: CGSize?
        private var truncationKey: TruncationKey?
        private var reportedTruncated: Bool?

        func invalidateCachedLayout() {
            cachedSize = nil
            cachedSizeKey = nil
            truncationKey = nil
        }

        func reportTruncationIfNeeded(width: CGFloat, limit: Int?) {
            guard let limit, width > 0, let attributedText,
                  onTruncatedChange != nil else { return }
            let key = TruncationKey(renderKey: renderKey, width: width, limit: limit)
            guard truncationKey != key else { return }
            truncationKey = key
            let truncated = RichTextView.exceedsLineLimit(attributedText,
                                                          width: width, limit: limit)
            guard reportedTruncated != truncated else { return }
            reportedTruncated = truncated
            let callback = onTruncatedChange
            DispatchQueue.main.async { callback?(truncated) }
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                      defaultAction: UIAction) -> UIAction? {
            // .link には本当の URL を入れ、行き先は属性の番号から引く
            let range = textItem.range
            guard range.location >= 0, range.location < textView.attributedText.length,
                  let index = textView.attributedText.attribute(
                      RichTextTextView.destinationKey, at: range.location,
                      effectiveRange: nil) as? Int,
                  links.indices.contains(index) else { return nil }
            let destination = links[index].destination
            return UIAction { [weak self] _ in self?.onOpen(destination) }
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
    static func makeAttributedString(content: RichTextContent, font: UIFont,
                                     textColor: UIColor, linkColor: UIColor,
                                     images: [URL: UIImage]) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.minimumLineHeight = font.lineHeight
        let result = NSMutableAttributedString()
        let nsText = content.text as NSString
        var cursor = 0

        func linkAttributes(_ linkIndex: Int) -> [NSAttributedString.Key: Any] {
            [.foregroundColor: linkColor,
             .link: content.links[linkIndex].destination.url,
             destinationKey: linkIndex]
        }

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
                    segment.addAttributes(linkAttributes(linkIndex),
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
                let size = RichTextView.displaySize(for: attachment, font: font)
                textAttachment.bounds = CGRect(x: 0, y: (font.capHeight - size.height) / 2,
                                               width: size.width, height: size.height)
                let segment = NSMutableAttributedString(attachment: textAttachment)
                segment.addAttributes([.font: font, .paragraphStyle: paragraphStyle],
                                      range: NSRange(location: 0, length: segment.length))
                if let linkIndex {
                    segment.addAttributes(linkAttributes(linkIndex),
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
