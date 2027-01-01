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
}
