//
//  RichTextTests.swift
//  StrixTests
//
//  実応答（動画 CfCDbu3vf2o の固定コメントと概要欄）を切り詰め、
//  名前と URL を伏せた形の固定データで確かめる。
//

import Testing
import Foundation
import UIKit
@testable import Strix

struct RichTextContentTests {

    private func commandRun(start: Int, length: Int, command: [String: Any]) -> [String: Any] {
        ["startIndex": start, "length": length,
         "onTap": ["innertubeCommand": command]]
    }

    private func attachmentRun(start: Int, length: Int, label: String,
                               url: String = "https://yt3.googleusercontent.com/emoji=s16-w24-h24-c-k-nd",
                               width: Double = 16, height: Double = 16) -> [String: Any] {
        ["startIndex": start, "length": length,
         "element": [
             "type": ["imageType": ["image": ["sources": [["url": url, "width": 16, "height": 16]]]]],
             "properties": [
                 "layoutProperties": [
                     "width": ["value": width, "unit": "DIMENSION_UNIT_POINT"],
                     "height": ["value": height, "unit": "DIMENSION_UNIT_POINT"]
                 ],
                 "accessibilityProperties": ["label": label]
             ]
         ]]
    }

    /// 固定コメントの形: 先頭のカスタム絵文字、redirect のリンク、チャンネルへのリンク
    @Test func pinnedCommentShape() {
        // ":_channelKansya:ありがとう\nhttps://example.com/page\nhttps://www.youtube.com/channel/UCtest"
        let text = ":_channelKansya:ありがとう\nhttps://example.com/page\nhttps://www.youtube.com/channel/UCtest"
        let content = RichTextContent(attributed: [
            "content": text,
            "commandRuns": [
                commandRun(start: 22, length: 24, command: [
                    "urlEndpoint": ["url": "https://www.youtube.com/redirect?event=comments&redir_token=dummy&q=https%3A%2F%2Fexample.com%2Fpage",
                                    "target": "TARGET_NEW_WINDOW", "nofollow": true]
                ]),
                commandRun(start: 47, length: 38, command: [
                    "browseEndpoint": ["browseId": "UCtest",
                                       "canonicalBaseUrl": "/channel/UCtest"]
                ])
            ],
            "attachmentRuns": [
                attachmentRun(start: 0, length: 16, label: "channelKansya")
            ],
            "styleRuns": [["startIndex": 22, "length": 24, "weightLabel": "FONT_WEIGHT_NORMAL"]]
        ])
        #expect(content?.text == text)
        #expect(content?.attachments.count == 1)
        #expect(content?.attachments.first?.range == NSRange(location: 0, length: 16))
        #expect(content?.attachments.first?.label == "channelKansya")
        #expect(content?.links.count == 2)
        #expect(content?.links.first?.destination == .url(URL(string: "https://example.com/page")!))
        #expect(content?.links.last?.destination == .channel(id: "UCtest"))
        #expect(content?.accessibilityText.hasPrefix("channelKansyaありがとう") == true)
    }

    /// 概要欄の形: 時刻リンク、省略表示の外部リンク、プレイリスト、長さ0のアイコン
    @Test func descriptionShape() {
        // "01:30 章\nhttps://example.com/very/long/pa...\n  • 動画  "
        let text = "01:30 章\nhttps://example.com/very/long/pa...\n  • 動画  "
        let content = RichTextContent(attributed: [
            "content": text,
            "commandRuns": [
                commandRun(start: 0, length: 5, command: [
                    "watchEndpoint": ["videoId": "CfCDbu3vf2o", "startTimeSeconds": 90]
                ]),
                commandRun(start: 8, length: 35, command: [
                    "urlEndpoint": ["url": "https://www.youtube.com/redirect?event=video_description&q=https%3A%2F%2Fexample.com%2Fvery%2Flong%2Fpath"]
                ]),
                commandRun(start: 45, length: 9, command: [
                    "browseEndpoint": ["browseId": "VLPLtest",
                                       "canonicalBaseUrl": "/playlist?list=PLtest"]
                ])
            ],
            "attachmentRuns": [
                attachmentRun(start: 47, length: 0, label: "",
                              url: "https://www.gstatic.com/youtube/img/watch/yt_favicon_ringo2.png",
                              width: 14, height: 10)
            ]
        ])
        #expect(content?.links.count == 3)
        #expect(content?.links[0].destination == .video(id: "CfCDbu3vf2o", startSeconds: 90))
        // 表示は「...」で省略されていても、リンク先は commandRuns の中身から取る
        #expect(content?.links[1].destination == .url(URL(string: "https://example.com/very/long/path")!))
        #expect(content?.links[2].destination == .url(URL(string: "https://www.youtube.com/playlist?list=PLtest")!))
        #expect(content?.attachments.first?.range == NSRange(location: 47, length: 0))
    }

    @Test func otherVideoAndYouTubeURL() {
        let content = RichTextContent(attributed: [
            "content": "動画 https://youtu.be/abc123?t=1m30s",
            "commandRuns": [
                commandRun(start: 0, length: 2, command: [
                    "watchEndpoint": ["videoId": "otherVideo1", "startTimeSeconds": 0]
                ]),
                commandRun(start: 3, length: 31, command: [
                    "urlEndpoint": ["url": "https://youtu.be/abc123?t=1m30s"]
                ])
            ]
        ])
        #expect(content?.links[0].destination == .video(id: "otherVideo1", startSeconds: 0))
        #expect(content?.links[1].destination == .video(id: "abc123", startSeconds: 90))
    }

    /// 絵文字（サロゲートペア）と結合文字の後ろでも UTF-16 の位置がずれない
    @Test func utf16OffsetsAfterEmoji() {
        // 😀(2) + 家族絵文字(11) + 空白(1) = 14 から "link"
        let text = "😀👨‍👩‍👧‍👦 link :_channelKansya:"
        let content = RichTextContent(attributed: [
            "content": text,
            "commandRuns": [
                commandRun(start: 14, length: 4, command: [
                    "urlEndpoint": ["url": "https://example.com"]
                ])
            ],
            "attachmentRuns": [
                attachmentRun(start: 19, length: 16, label: "channelKansya")
            ]
        ])
        let nsText = text as NSString
        #expect(content?.links.first.map { nsText.substring(with: $0.range) } == "link")
        #expect(content?.attachments.first.map { nsText.substring(with: $0.range) } == ":_channelKansya:")
    }

    /// 範囲が壊れていても落ちず、本文は残る
    @Test func brokenRangesKeepText() {
        let content = RichTextContent(attributed: [
            "content": "短い本文",
            "commandRuns": [
                commandRun(start: 100, length: 10, command: [
                    "urlEndpoint": ["url": "https://example.com"]
                ]),
                commandRun(start: 2, length: 100, command: [
                    "urlEndpoint": ["url": "https://example.com/overrun"]
                ]),
                commandRun(start: -1, length: 2, command: [
                    "urlEndpoint": ["url": "https://example.com/negative"]
                ])
            ],
            "attachmentRuns": [
                attachmentRun(start: 50, length: 16, label: "nowhere")
            ]
        ])
        #expect(content?.text == "短い本文")
        #expect(content?.links.count == 1)
        #expect(content?.links.first?.range == NSRange(location: 2, length: 2))
        #expect(content?.attachments.isEmpty == true)
    }

    /// length が Int.max でも溢れず、本文の末尾で抑えられる
    @Test func hugeLengthDoesNotOverflow() {
        let content = RichTextContent(attributed: [
            "content": "短い本文",
            "commandRuns": [
                commandRun(start: 2, length: Int.max, command: [
                    "urlEndpoint": ["url": "https://example.com/huge"]
                ])
            ],
            "attachmentRuns": [
                attachmentRun(start: 0, length: Int.max, label: "huge")
            ]
        ])
        #expect(content?.links.first?.range == NSRange(location: 2, length: 2))
        #expect(content?.attachments.first?.range == NSRange(location: 0, length: 4))
    }

    @Test func noRunsAndUnsafeSchemes() {
        let plain = RichTextContent(attributed: ["content": "ただの本文"])
        #expect(plain?.links.isEmpty == true)
        #expect(plain?.attachments.isEmpty == true)

        #expect(RichTextContent.destination(fromURLString: "javascript:alert(1)") == nil)
        #expect(RichTextContent.destination(
            fromURLString: "https://www.youtube.com/redirect?q=javascript%3Aalert(1)") == nil)
        #expect(RichTextContent.destination(fromURLString: "ftp://example.com") == nil)
        #expect(RichTextContent(attributed: ["commandRuns": []]) == nil)
    }

    /// コメント取得のパースでリンクと絵文字が残る
    @Test func parseCommentsKeepsRichText() {
        let json: [String: Any] = [
            "frameworkUpdates": ["entityBatchUpdate": ["mutations": [
                ["payload": ["commentEntityPayload": [
                    "properties": [
                        "commentId": "c1",
                        "content": [
                            "content": ":_channelKansya:https://example.com",
                            "commandRuns": [commandRun(start: 16, length: 19, command: [
                                "urlEndpoint": ["url": "https://www.youtube.com/redirect?q=https%3A%2F%2Fexample.com"]
                            ])],
                            "attachmentRuns": [attachmentRun(start: 0, length: 16, label: "channelKansya")]
                        ],
                        "publishedTime": "1日前"
                    ],
                    "author": ["displayName": "@channel"],
                    "toolbar": ["replyCount": "0"]
                ]]]
            ]]]
        ]
        let (comments, _) = ContentClient.parseComments(from: json)
        #expect(comments.count == 1)
        #expect(comments.first?.content.links.first?.destination == .url(URL(string: "https://example.com")!))
        #expect(comments.first?.content.attachments.count == 1)
    }

    /// 概要欄の抽出でリンクが残る（attributedDescription の形）
    @Test func extractDescriptionKeepsLinks() {
        let json: [String: Any] = [
            "videoSecondaryInfoRenderer": [
                "attributedDescription": [
                    "content": "01:30 章",
                    "commandRuns": [commandRun(start: 0, length: 5, command: [
                        "watchEndpoint": ["videoId": "CfCDbu3vf2o", "startTimeSeconds": 90]
                    ])]
                ]
            ]
        ]
        let (desc, _, _) = ContentClient.extractVideoDescription(from: json)
        #expect(desc?.text == "01:30 章")
        #expect(desc?.links.first?.destination == .video(id: "CfCDbu3vf2o", startSeconds: 90))
    }

    /// 長押しのコピーで使う本当の URL
    @Test func destinationURL() {
        #expect(RichTextContent.Destination.video(id: "CfCDbu3vf2o", startSeconds: 90).url
            == URL(string: "https://www.youtube.com/watch?v=CfCDbu3vf2o&t=90")!)
        #expect(RichTextContent.Destination.video(id: "CfCDbu3vf2o", startSeconds: nil).url
            == URL(string: "https://www.youtube.com/watch?v=CfCDbu3vf2o")!)
        #expect(RichTextContent.Destination.channel(id: "UCtest").url
            == URL(string: "https://www.youtube.com/channel/UCtest")!)
        #expect(RichTextContent.Destination.url(URL(string: "https://note.com/think_mp4")!).url
            == URL(string: "https://note.com/think_mp4")!)
    }

    /// 壊れた開始時刻で落ちず、開始時刻なしの動画リンクになる
    @Test func invalidStartSeconds() {
        for value in ["1e20", "inf", "nan", "-5", "99999999999999999999h",
                      "１２３", "99999999999999999999", "1000001", "1.5", ""] {
            let destination = RichTextContent.destination(
                fromURLString: "https://youtu.be/abc123?t=\(value)")
            #expect(destination == .video(id: "abc123", startSeconds: nil),
                    "t=\(value)")
        }
        // 正しい形は今までどおり
        #expect(RichTextContent.destination(fromURLString: "https://youtu.be/abc123?t=90")
            == .video(id: "abc123", startSeconds: 90))
        #expect(RichTextContent.destination(fromURLString: "https://youtu.be/abc123?t=1h2m3s")
            == .video(id: "abc123", startSeconds: 3723))
        #expect(RichTextContent.destination(fromURLString: "https://youtu.be/abc123?t=0")
            == .video(id: "abc123", startSeconds: 0))
        // watchEndpoint の startTimeSeconds も同じ確かめをする
        for start in [1e20, Double.infinity, Double.nan, -5.0, 1_000_001.0] {
            let content = RichTextContent(attributed: [
                "content": "動画",
                "commandRuns": [commandRun(start: 0, length: 2, command: [
                    "watchEndpoint": ["videoId": "abc123", "startTimeSeconds": start]
                ])]
            ])
            #expect(content?.links.first?.destination
                == .video(id: "abc123", startSeconds: nil), "start=\(start)")
        }
        // url 側も範囲外で落ちず、t を付けない
        for start in [1e20, Double.infinity, Double.nan, -5.0] {
            #expect(RichTextContent.Destination.video(id: "abc123", startSeconds: start).url
                == URL(string: "https://www.youtube.com/watch?v=abc123")!)
        }
    }

    /// 絵文字画像の URL の大きさ指定を表示に必要な画素数以上へ替える
    @Test func upscaledEmojiImageURL() {
        let base = "https://yt3.googleusercontent.com/emoji"
        #expect(RichTextView.upscaledImageURL(
            URL(string: base + "=s16-w24-h24-c-k-nd")!,
            targetPixelSize: CGSize(width: 64, height: 64))
            == URL(string: base + "=s64-w64-h64-c-k-nd")!)
        #expect(RichTextView.upscaledImageURL(
            URL(string: base + "=w24-h24")!,
            targetPixelSize: CGSize(width: 48, height: 72))
            == URL(string: base + "=w48-h72")!)
        #expect(RichTextView.upscaledImageURL(
            URL(string: base + "=s48")!,
            targetPixelSize: CGSize(width: 64, height: 64))
            == URL(string: base + "=s64")!)
        // もう十分大きいものは小さくしない
        #expect(RichTextView.upscaledImageURL(
            URL(string: base + "=s128-w128-h128")!,
            targetPixelSize: CGSize(width: 64, height: 64))
            == URL(string: base + "=s128-w128-h128")!)
        // 形が違う URL はそのまま
        let png = URL(string: "https://www.gstatic.com/youtube/img/watch/yt_favicon_ringo2.png")!
        #expect(RichTextView.upscaledImageURL(png, targetPixelSize: CGSize(width: 64, height: 64)) == png)
        let nested = URL(string: "https://example.com/=s16-w24-h24/image.png")!
        #expect(RichTextView.upscaledImageURL(nested, targetPixelSize: CGSize(width: 64, height: 64)) == nested)
    }

    /// 極端な絵文字寸法は既定の大きさへ落とし、表示サイズを有限に保つ
    @Test func invalidLayoutSizeFallsBackToDefault() {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        for (width, height) in [(1e308, 16.0), (0.0, 16.0), (-16.0, 16.0),
                                (16.0, 1e308), (16.0, 0.0), (16.0, -16.0),
                                (513.0, 16.0), (Double.infinity, 16.0)] {
            let content = RichTextContent(attributed: [
                "content": ":_emoji:",
                "attachmentRuns": [attachmentRun(start: 0, length: 8, label: "emoji",
                                                 width: width, height: height)]
            ])
            let attachment = content?.attachments.first
            #expect(attachment != nil, "width=\(width) height=\(height)")
            #expect(attachment?.layoutWidth == nil, "width=\(width) height=\(height)")
            #expect(attachment?.layoutHeight == nil, "width=\(width) height=\(height)")
            if let attachment {
                let size = RichTextView.displaySize(for: attachment, font: font)
                #expect(size.width.isFinite && size.width > 0)
                #expect(size.height.isFinite && size.height > 0)
            }
        }
        // 妥当な寸法はそのまま残る
        let valid = RichTextContent(attributed: [
            "content": ":_emoji:",
            "attachmentRuns": [attachmentRun(start: 0, length: 8, label: "emoji",
                                             width: 24, height: 12)]
        ])
        #expect(valid?.attachments.first?.layoutWidth == 24)
        #expect(valid?.attachments.first?.layoutHeight == 12)
    }

    /// 続きを読むの判定は本体と同じ属性付き文字列から1回で出す
    @Test func exceedsLineLimit() {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        func text(_ lines: Int) -> NSAttributedString {
            NSAttributedString(string: Array(repeating: "あ", count: lines).joined(separator: "\n"),
                               attributes: [.font: font])
        }
        #expect(!RichTextView.exceedsLineLimit(text(4), width: 200, limit: 4))
        #expect(RichTextView.exceedsLineLimit(text(5), width: 200, limit: 4))
    }

    /// 切り捨て位置の直前が添付画像でも、画像が増えず「…」で終わる
    @Test func truncatedKeepsAttachmentCount() {
        let font = UIFont.preferredFont(forTextStyle: .caption1)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = font.lineHeight
        func attachment() -> NSAttributedString {
            let textAttachment = NSTextAttachment()
            textAttachment.image = UIImage(systemName: "star")
            let size = RichTextView.displaySize(
                for: RichTextContent.Attachment(
                    range: NSRange(location: 0, length: 1),
                    imageURL: URL(string: "https://example.com/emoji.png")!,
                    label: "emoji", layoutWidth: 16, layoutHeight: 16),
                font: font)
            textAttachment.bounds = CGRect(x: 0, y: (font.capHeight - size.height) / 2,
                                           width: size.width, height: size.height)
            let segment = NSMutableAttributedString(attachment: textAttachment)
            segment.addAttributes([.font: font, .paragraphStyle: paragraph],
                                  range: NSRange(location: 0, length: segment.length))
            return segment
        }
        func text(_ string: String) -> NSAttributedString {
            NSAttributedString(string: string,
                               attributes: [.font: font, .paragraphStyle: paragraph])
        }
        // 固定コメントの1行目（先頭と末尾に絵文字が1つずつ）と、その後の本文
        let full = NSMutableAttributedString()
        full.append(attachment())
        full.append(text("本年最後の動画となります。今年も沢山ありがとうございました"))
        full.append(attachment())
        full.append(text("\nそして、この動画のために緊急で0から全て創り直しました。魂の年末。駆け抜けました。\n来年は行きたいところまで行きましょう。"))

        func attachmentCount(_ string: NSAttributedString) -> Int {
            string.string.filter { $0 == "\u{FFFC}" }.count
        }
        // プレビュー（2行）: 絵文字は先頭と末尾の2つのまま
        let preview = RichTextView.truncated(full, width: 300, limit: 2)
        #expect(attachmentCount(preview) == 2)
        #expect(preview.string.hasSuffix("…"))
        #expect(!RichTextView.exceedsLineLimit(preview, width: 300, limit: 2))
        // 折りたたみ（4行）でも増えない
        let collapsed = RichTextView.truncated(full, width: 300, limit: 4)
        #expect(attachmentCount(collapsed) == 2)
        #expect(!RichTextView.exceedsLineLimit(collapsed, width: 300, limit: 4))
        // 収まる場合はそのまま
        let short = text("短い本文")
        #expect(RichTextView.truncated(short, width: 300, limit: 2) == short)
    }

    /// 家族の絵文字（結合文字）ばかりでも、入る行を落とさない
    @Test func truncatedKeepsComposedCharacterLines() {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let family = "👨‍👩‍👧‍👦"
        let full = NSAttributedString(
            string: Array(repeating: family, count: 10).joined(separator: "\n"),
            attributes: [.font: font])
        let result = RichTextView.truncated(full, width: 300, limit: 2)
        #expect(result.string.components(separatedBy: family).count - 1 == 2)
        #expect(result.string.contains("\n"))
        #expect(result.string.hasSuffix("…"))
        #expect(!RichTextView.exceedsLineLimit(result, width: 300, limit: 2))
    }

    /// リンク判定は右から左へ読む行でも、行末の先の空白でも間違わない
    @MainActor
    @Test func isLinkRightToLeftAndBlank() {
        func makeTextView(_ text: String, linkRange: NSRange) -> UITextView {
            let font = UIFont.preferredFont(forTextStyle: .subheadline)
            let attributed = NSMutableAttributedString(
                string: text, attributes: [.font: font])
            attributed.addAttribute(.link, value: URL(string: "https://example.com")!,
                                    range: linkRange)
            let textView = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
            textView.isEditable = false
            textView.isScrollEnabled = false
            textView.textContainerInset = .zero
            textView.textContainer.lineFragmentPadding = 0
            textView.attributedText = attributed
            textView.layoutIfNeeded()
            return textView
        }
        func center(of range: NSRange, in textView: UITextView) -> CGPoint {
            let start = textView.position(from: textView.beginningOfDocument,
                                          offset: range.location)!
            let end = textView.position(from: start, offset: range.length)!
            let rect = textView.firstRect(for: textView.textRange(from: start, to: end)!)
            return CGPoint(x: rect.midX, y: rect.midY)
        }

        // アラビア語の行の中のリンク（「ここを押す」の部分）
        let rtlText = "مرحبا اضغط هنا من فضلك"
        let rtlLink = (rtlText as NSString).range(of: "اضغط هنا")
        let rtlView = makeTextView(rtlText, linkRange: rtlLink)
        let rtlLinkCenter = center(of: rtlLink, in: rtlView)
        #expect(RichTextView.isLink(at: rtlLinkCenter, in: rtlView))
        let rtlPlain = (rtlText as NSString).range(of: "مرحبا")
        #expect(!RichTextView.isLink(at: center(of: rtlPlain, in: rtlView), in: rtlView))

        // 短い行の行末より先の空白はリンクではない（左から右・右から左の両方）
        let ltrText = "link"
        let ltrView = makeTextView(ltrText, linkRange: NSRange(location: 0, length: 4))
        let ltrCenter = center(of: NSRange(location: 0, length: 4), in: ltrView)
        #expect(RichTextView.isLink(at: ltrCenter, in: ltrView))
        #expect(!RichTextView.isLink(at: CGPoint(x: 290, y: ltrCenter.y), in: ltrView))

        let shortRTL = "رابط"
        let rtlShortView = makeTextView(
            shortRTL, linkRange: NSRange(location: 0, length: (shortRTL as NSString).length))
        let rtlCenter = center(
            of: NSRange(location: 0, length: (shortRTL as NSString).length), in: rtlShortView)
        #expect(RichTextView.isLink(at: rtlCenter, in: rtlShortView))
        #expect(!RichTextView.isLink(at: CGPoint(x: 10, y: rtlCenter.y), in: rtlShortView))
    }

    /// 長さ0の絵文字も読み上げ本文に名前が入る
    @Test func accessibilityTextIncludesZeroLengthAttachment() {
        let content = RichTextContent(
            text: "動画",
            attachments: [RichTextContent.Attachment(
                range: NSRange(location: 0, length: 0),
                imageURL: URL(string: "https://example.com/icon.png")!,
                label: "YouTube", layoutWidth: 14, layoutHeight: 10)])
        #expect(content.accessibilityText == "YouTube動画")
    }

    /// attachmentRuns が無い応答でも、customEmojis の短縮名から絵文字を出す
    @Test func customEmojiShortcutFallback() {
        let url = URL(string: "https://yt3.googleusercontent.com/emoji=w48-h48-c-k-nd")!
        let emojis = [
            RichTextContent.CustomEmoji(shortcut: ":_channelKansya:", imageURL: url, label: "channelKansya"),
            RichTextContent.CustomEmoji(shortcut: ":channelKansya:", imageURL: url, label: "channelKansya")
        ]
        let content = RichTextContent(attributed: [
            "content": ":_channelKansya:ありがとう:_channelKansya:"
        ], customEmojis: emojis)
        #expect(content?.attachments.count == 2)
        #expect(content?.attachments.first?.range == NSRange(location: 0, length: 16))
        #expect(content?.attachments.last?.range == NSRange(location: 21, length: 16))
        #expect(content?.attachments.first?.imageURL == url)
        #expect(content?.accessibilityText == "channelKansyaありがとうchannelKansya")

        // attachmentRuns がある応答では二重にしない
        let withRuns = RichTextContent(attributed: [
            "content": ":_channelKansya:ありがとう",
            "attachmentRuns": [attachmentRun(start: 0, length: 16, label: "channelKansya")]
        ], customEmojis: emojis)
        #expect(withRuns?.attachments.count == 1)

        // 対応に無い短縮名は文字のまま残す
        let unknown = RichTextContent(attributed: [
            "content": ":_unknown:です"
        ], customEmojis: emojis)
        #expect(unknown?.attachments.isEmpty == true)
    }

    /// コメント応答の customEmojis を読み、attachmentRuns なしでも絵文字が付く
    @Test func parseCommentsCustomEmojiFallback() {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [[
                "reloadContinuationItemsCommand": ["continuationItems": [[
                    "commentsHeaderRenderer": ["customEmojis": [[
                        "shortcuts": [":_channelKansya:", ":channelKansya:"],
                        "image": [
                            "thumbnails": [
                                ["url": "https://yt3.googleusercontent.com/emoji=w24-h24-c-k-nd", "width": 24, "height": 24],
                                ["url": "https://yt3.googleusercontent.com/emoji=w48-h48-c-k-nd", "width": 48, "height": 48]
                            ],
                            "accessibility": ["accessibilityData": ["label": "channelKansya"]]
                        ]
                    ]]]
                ]]]
            ]],
            "frameworkUpdates": ["entityBatchUpdate": ["mutations": [
                ["payload": ["commentEntityPayload": [
                    "properties": [
                        "commentId": "c1",
                        "content": ["content": ":_channelKansya:ありがとう"],
                        "publishedTime": "1日前"
                    ],
                    "author": ["displayName": "@channel"],
                    "toolbar": ["replyCount": "0"]
                ]]]
            ]]]
        ]
        let (comments, _) = ContentClient.parseComments(from: json)
        #expect(comments.first?.content.attachments.count == 1)
        #expect(comments.first?.content.attachments.first?.imageURL.absoluteString
            == "https://yt3.googleusercontent.com/emoji=w48-h48-c-k-nd")
        #expect(comments.first?.content.attachments.first?.label == "channelKansya")
    }

    /// // 始まりの画像 URL は https として読む
    @Test func protocolRelativeImageURL() {
        let content = RichTextContent(attributed: [
            "content": ":_emoji:",
            "attachmentRuns": [attachmentRun(
                start: 0, length: 8, label: "emoji",
                url: "//yt3.googleusercontent.com/emoji=s16-w24-h24-c-k-nd")]
        ])
        #expect(content?.attachments.first?.imageURL.absoluteString
            == "https://yt3.googleusercontent.com/emoji=s16-w24-h24-c-k-nd")
        #expect(RichTextContent.imageURL(from: "javascript:alert(1)") == nil)
    }

    /// 1つが遅くても、取れたものから出す
    @MainActor @Test func imageLoaderEmitsAsLoaded() async {
        let fast = URL(string: "https://example.com/fast.png")!
        let slow = URL(string: "https://example.com/slow.png")!
        let recorder = LoadRecorder()
        await RichTextImageLoader.load(
            targets: [(url: fast, targetPixelSize: CGSize(width: 52, height: 52)),
                      (url: slow, targetPixelSize: CGSize(width: 52, height: 52))],
            retryDelays: [],
            fetch: { url, _ in
                if url == slow { try? await Task.sleep(for: .milliseconds(300)) }
                return Self.testImage
            },
            onLoad: { url, _ in recorder.record(url) }
        )
        #expect(recorder.loaded == [fast, slow])
    }

    /// 失敗した分だけ時間をおいて取り直し、成功した分は取り直さない
    @MainActor @Test func imageLoaderRetriesOnlyFailures() async {
        let ok = URL(string: "https://example.com/ok.png")!
        let flaky = URL(string: "https://example.com/flaky.png")!
        let counter = FetchCounter()
        let recorder = LoadRecorder()
        await RichTextImageLoader.load(
            targets: [(url: ok, targetPixelSize: CGSize(width: 52, height: 52)),
                      (url: flaky, targetPixelSize: CGSize(width: 52, height: 52))],
            retryDelays: [.milliseconds(10), .milliseconds(10)],
            fetch: { url, _ in
                let attempt = await counter.next(for: url)
                if url == flaky && attempt < 3 { return nil }
                return Self.testImage
            },
            onLoad: { url, _ in recorder.record(url) }
        )
        #expect(await counter.count(for: ok) == 1)
        #expect(await counter.count(for: flaky) == 3)
        #expect(Set(recorder.loaded) == [ok, flaky])
    }

    /// 全部失敗しても回数で打ち切り、成功した分は出る
    @MainActor @Test func imageLoaderStopsAfterRetries() async {
        let ok = URL(string: "https://example.com/ok.png")!
        let bad = URL(string: "https://example.com/bad.png")!
        let counter = FetchCounter()
        let recorder = LoadRecorder()
        await RichTextImageLoader.load(
            targets: [(url: ok, targetPixelSize: CGSize(width: 52, height: 52)),
                      (url: bad, targetPixelSize: CGSize(width: 52, height: 52))],
            retryDelays: [.milliseconds(10)],
            fetch: { url, _ in
                _ = await counter.next(for: url)
                return url == ok ? Self.testImage : nil
            },
            onLoad: { url, _ in recorder.record(url) }
        )
        #expect(await counter.count(for: bad) == 2)
        #expect(recorder.loaded == [ok])
    }

    private static var testImage: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
    }
}

/// 取得の回数を数える（並行に呼ばれるため actor）
private actor FetchCounter {
    private var counts: [URL: Int] = [:]
    func next(for url: URL) -> Int {
        counts[url, default: 0] += 1
        return counts[url]!
    }
    func count(for url: URL) -> Int { counts[url] ?? 0 }
}

/// 出た順を記録する
@MainActor
private final class LoadRecorder {
    private(set) var loaded: [URL] = []
    func record(_ url: URL) { loaded.append(url) }
}
