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
        }
        guard !needed.isEmpty else { return }

        // 取れたものから出し、失敗した分だけ時間をおいて取り直す
        await RichTextImageLoader.load(
            targets: needed.map { (url: $0.key, targetPixelSize: $0.value) },
            fetch: { url, target in await Self.fetchImage(url: url, targetPixelSize: target) },
            onLoad: { url, image in images[url] = image }
        )
    }

    /// 大きさを替えた URL で取り、だめなら元の URL で取る
    private static func fetchImage(url: URL, targetPixelSize: CGSize) async -> UIImage? {
        let upscaled = upscaledImageURL(url, targetPixelSize: targetPixelSize)
        if upscaled != url,
           let image = try? await ImagePipeline.shared.image(for: upscaled) {
            return image
        }
        return try? await ImagePipeline.shared.image(for: url)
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

    /// 行数制限に収まるよう末尾を切り、「…」を付けた文字列を返す。
    /// UITextView の truncatingTail は、切り捨て位置の直前が添付画像だと
    /// その画像をもう1つ描いてしまうため、切り捨てはここで行う。
    static func truncated(_ attributedText: NSAttributedString,
                          width: CGFloat, limit: Int) -> NSAttributedString {
        guard width > 0, limit > 0,
              exceedsLineLimit(attributedText, width: width, limit: limit) else {
            return attributedText
        }
        let nsText = attributedText.string as NSString
        // 制限行目の次の行が始まる位置より先は、どう切っても入らない
        var upperBound = attributedText.length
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
            let elementStart = storage.offset(from: layoutManager.documentRange.location,
                                              to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                lines += 1
                if lines == limit + 1 {
                    upperBound = elementStart + line.characterRange.location
                    return false
                }
            }
            return true
        }

        var ellipsisAttributes = attributedText.attributes(at: 0, effectiveRange: nil)
        ellipsisAttributes[.link] = nil
        ellipsisAttributes[.attachment] = nil
        ellipsisAttributes[RichTextTextView.destinationKey] = nil

        func candidate(prefixLength: Int) -> NSAttributedString {
            var end = min(prefixLength, attributedText.length)
            while end > 0 {
                let character = nsText.substring(with: NSRange(location: end - 1, length: 1))
                guard character == " " || character == "\n" || character == "\t" else { break }
                end -= 1
            }
            let result = NSMutableAttributedString(
                attributedString: attributedText.attributedSubstring(
                    from: NSRange(location: 0, length: end)))
            result.append(NSAttributedString(string: "…", attributes: ellipsisAttributes))
            return result
        }
        func fits(_ prefixLength: Int) -> Bool {
            !exceedsLineLimit(candidate(prefixLength: prefixLength), width: width, limit: limit)
        }

        // 「…」まで含めて制限行に収まる最長の接頭辞を、文字の境界の上で二分探索する
        var boundaries = [0]
        while boundaries.last! < upperBound {
            let composed = nsText.rangeOfComposedCharacterSequence(at: boundaries.last!)
            let next = composed.location + composed.length
            guard next > boundaries.last!, next <= upperBound else { break }
            boundaries.append(next)
        }
        var lowIndex = 0
        var highIndex = boundaries.count - 1
        while lowIndex < highIndex {
            let midIndex = (lowIndex + highIndex + 1) / 2
            if fits(boundaries[midIndex]) {
                lowIndex = midIndex
            } else {
                highIndex = midIndex - 1
            }
        }
        var result = candidate(prefixLength: boundaries[lowIndex])
        while lowIndex > 0, exceedsLineLimit(result, width: width, limit: limit) {
            lowIndex -= 1
            result = candidate(prefixLength: boundaries[lowIndex])
        }
        return result
    }

    /// 押した場所がリンクかどうかを返す。
    /// 右から左へ読む行でも間違わないよう、文字位置は UITextView の標準の取得に任せ、
    /// その文字の矩形に点が入っていることまで確かめる（行末の先の空白をリンクとしない）。
    static func isLink(at point: CGPoint, in textView: UITextView) -> Bool {
        guard textView.attributedText.length > 0,
              let range = textView.characterRange(at: point) else { return false }
        let index = textView.offset(from: textView.beginningOfDocument, to: range.start)
        guard index >= 0, index < textView.attributedText.length else { return false }
        var effectiveRange = NSRange(location: 0, length: 0)
        let attributes = textView.attributedText.attributes(
            at: index, effectiveRange: &effectiveRange)
        guard attributes[RichTextTextView.destinationKey] != nil
            || attributes[.link] != nil else { return false }
        // 文字単位の矩形は結合文字などでずれるため、リンク範囲全体の矩形で確かめる
        guard let start = textView.position(from: textView.beginningOfDocument,
                                            offset: effectiveRange.location),
            let end = textView.position(from: start, offset: effectiveRange.length),
            let linkRange = textView.textRange(from: start, to: end) else { return false }
        let rects = textView.selectionRects(for: linkRange).map(\.rect)
            .filter { !$0.isEmpty && $0.width.isFinite && $0.height.isFinite }
        return rects.contains { $0.insetBy(dx: -2, dy: -2).contains(point) }
    }
}

/// 絵文字画像の取得。1つの遅れや失敗で全部を待たせないよう、取れたものから渡し、
/// 失敗した分だけ時間をおいて数回取り直す。途中で取り消されても、渡し済みは残る。
enum RichTextImageLoader {
    static func load(targets: [(url: URL, targetPixelSize: CGSize)],
                     retryDelays: [Duration] = [.seconds(1), .seconds(3)],
                     fetch: @escaping @Sendable (URL, CGSize) async -> UIImage?,
                     onLoad: @escaping @MainActor (URL, UIImage) -> Void) async {
        var remaining = targets
        for attempt in 0...retryDelays.count {
            if attempt > 0 {
                try? await Task.sleep(for: retryDelays[attempt - 1])
                if Task.isCancelled { return }
            }
            var failed: [(url: URL, targetPixelSize: CGSize)] = []
            await withTaskGroup(of: (URL, CGSize, UIImage?).self) { group in
                for target in remaining {
                    group.addTask {
                        (target.url, target.targetPixelSize,
                         await fetch(target.url, target.targetPixelSize))
                    }
                }
                for await (url, targetPixelSize, image) in group {
                    if let image {
                        await onLoad(url, image)
                    } else {
                        failed.append((url: url, targetPixelSize: targetPixelSize))
                    }
                }
            }
            remaining = failed
            if remaining.isEmpty || Task.isCancelled { return }
        }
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
        // 行数制限の切り捨ては RichTextView.truncated で行う
        container.lineBreakMode = .byWordWrapping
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
            coordinator.applyDisplay(to: textView, width: coordinator.lastWidth,
                                     lineLimit: lineLimit)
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
        coordinator.applyDisplay(to: textView, width: coordinator.lastWidth,
                                 lineLimit: lineLimit)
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
        coordinator.applyDisplay(to: textView, width: width, lineLimit: lineLimit)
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
        private var displayedKey: SizeKey?

        func invalidateCachedLayout() {
            cachedSize = nil
            cachedSizeKey = nil
            truncationKey = nil
            displayedKey = nil
        }

        /// 行数制限に合わせて切り捨てた文字列を表示する（幅が決まってから）
        func applyDisplay(to textView: UITextView, width: CGFloat, lineLimit: Int?) {
            guard width > 0, let attributedText else { return }
            let key = SizeKey(renderKey: renderKey, width: width, lineLimit: lineLimit)
            guard displayedKey != key else { return }
            displayedKey = key
            cachedSize = nil
            cachedSizeKey = nil
            let displayed = lineLimit.map {
                RichTextView.truncated(attributedText, width: width, limit: $0)
            } ?? attributedText
            if textView.attributedText != displayed {
                textView.attributedText = displayed
            }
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

        private static func isLink(at point: CGPoint, in textView: UITextView) -> Bool {
            RichTextView.isLink(at: point, in: textView)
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
