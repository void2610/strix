//
//  SearchSuggestionTests.swift
//  StrixTests
//

import Foundation
import Testing
@testable import Strix

// MARK: - 検索サジェスト抑止・再取得 ユニットテスト (#49)

struct SearchSuggestionTests {

    @Test func loadSuggestionsIsSkippedForLastSubmittedQuery() async {
        var suggestCalls = 0
        let client = ContentClient.mock(
            search: { _ in ([], nil) },
            searchSuggestions: { _ in
                suggestCalls += 1
                return ["ヨルシカ ライブ 2026"]
            }
        )
        let vm = SearchViewModel(client: client)

        await vm.search("ヨルシカ ライブ")
        await vm.loadSuggestions("ヨルシカ ライブ")

        #expect(suggestCalls == 0)
        #expect(vm.suggestions.isEmpty)
    }

    @Test func loadSuggestionsFetchesForDifferentQueryAfterSearch() async {
        var receivedQueries: [String] = []
        let client = ContentClient.mock(
            search: { _ in ([], nil) },
            searchSuggestions: { q in
                receivedQueries.append(q)
                return ["\(q) 候補1", "\(q) 候補2"]
            }
        )
        let vm = SearchViewModel(client: client)

        await vm.search("A")
        await vm.loadSuggestions("B")

        #expect(receivedQueries == ["B"])
        #expect(vm.suggestions == ["B 候補1", "B 候補2"])
    }

    @Test func loadSuggestionsWorksForSameQueryAfterReset() async {
        var suggestCalls = 0
        let client = ContentClient.mock(
            search: { _ in ([], nil) },
            searchSuggestions: { q in
                suggestCalls += 1
                return ["\(q) 再取得"]
            }
        )
        let vm = SearchViewModel(client: client)

        await vm.search("A")
        vm.reset()
        await vm.loadSuggestions("A")

        #expect(suggestCalls == 1)
        #expect(vm.suggestions == ["A 再取得"])
    }
}
