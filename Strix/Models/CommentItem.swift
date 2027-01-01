//
//  CommentItem.swift
//  Strix
//
//  Created by Shuya Izumi on 2026/04/14.
//

import Foundation

/// コメント1件分のデータ
struct CommentItem: Identifiable {
    let id: String
    let authorName: String
    let authorAvatarURL: URL?
    /// リンクとカスタム絵文字を含む本文
    let content: RichTextContent
    let publishedTimeText: String?
    let likeCountText: String?
    let replyCount: Int
    /// 返信スレッドを読み込むための continuation token（トップレベルコメントのみ）
    var repliesContinuation: String?

    var contentText: String { content.text }

    init(id: String, authorName: String, authorAvatarURL: URL?,
         content: RichTextContent, publishedTimeText: String?,
         likeCountText: String?, replyCount: Int,
         repliesContinuation: String? = nil) {
        self.id = id
        self.authorName = authorName
        self.authorAvatarURL = authorAvatarURL
        self.content = content
        self.publishedTimeText = publishedTimeText
        self.likeCountText = likeCountText
        self.replyCount = replyCount
        self.repliesContinuation = repliesContinuation
    }

    init(id: String, authorName: String, authorAvatarURL: URL?,
         contentText: String, publishedTimeText: String?,
         likeCountText: String?, replyCount: Int,
         repliesContinuation: String? = nil) {
        self.init(id: id, authorName: authorName, authorAvatarURL: authorAvatarURL,
                  content: RichTextContent(text: contentText),
                  publishedTimeText: publishedTimeText, likeCountText: likeCountText,
                  replyCount: replyCount, repliesContinuation: repliesContinuation)
    }
}
